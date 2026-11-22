"""Local, lazily indexed Pixel Art Atlas access; no third-party packages required.

The first search builds a persistent FTS index, and the first image request
extracts the token array. Both operations may take time and disk space; callers
should execute them off their request/event-loop thread. Cache files are keyed
by the ZIP's identity and built atomically under an interprocess lock.
"""
from __future__ import annotations

import ast
import contextlib
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import sqlite3
import struct
import tempfile
import zipfile
import zlib


class Atlas:
    """Access a local Atlas ZIP. Constructing this object does no indexing.

    ``search`` returns dictionaries with integer ``id``, ``caption`` and
    ``subject``. ``png`` returns PNG bytes; index 0 is transparent. Invalid IDs
    raise ValueError (including booleans and IDs outside the atlas). Invalid
    limits raise ValueError. Missing or malformed archive/cache data raises
    OSError, ValueError, zipfile.BadZipFile, or sqlite3.Error as appropriate.
    """

    def __init__(self, zip_path: Path, cache_dir: Path):
        self.zip_path = Path(zip_path).resolve()
        self.cache_dir = Path(cache_dir).resolve()
        stat = self.zip_path.stat()
        identity = f'{self.zip_path}:{stat.st_size}:{stat.st_mtime_ns}'
        self._key = hashlib.sha256(identity.encode()).hexdigest()[:20]
        self._base = self.cache_dir / self._key

    @contextlib.contextmanager
    def _lock(self):
        self._base.mkdir(parents=True, exist_ok=True)
        with (self._base / 'build.lock').open('a+b') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            try:
                yield
            finally:
                fcntl.flock(lock, fcntl.LOCK_UN)

    def _temporary(self):
        fd, name = tempfile.mkstemp(dir=self._base, prefix='.building-')
        os.close(fd)
        return Path(name)

    @staticmethod
    def _npy_header(stream):
        if stream.read(6) != b'\x93NUMPY':
            raise ValueError('invalid NPY magic')
        version = stream.read(2)
        if version == b'\x01\x00':
            length_bytes = stream.read(2)
            if len(length_bytes) != 2:
                raise ValueError('truncated NPY header')
            length = struct.unpack('<H', length_bytes)[0]
        elif version in (b'\x02\x00', b'\x03\x00'):
            length_bytes = stream.read(4)
            if len(length_bytes) != 4:
                raise ValueError('truncated NPY header')
            length = struct.unpack('<I', length_bytes)[0]
        else:
            raise ValueError('unsupported NPY version')
        if length > 65536:
            raise ValueError('NPY header too large')
        header = ast.literal_eval(stream.read(length).decode('latin1'))
        if not isinstance(header, dict) or header.get('fortran_order') is not False:
            raise ValueError('unsupported NPY layout')
        return header, stream.tell()

    def _index(self):
        path = self._base / 'metadata.sqlite3'
        if path.is_file():
            return path
        with self._lock():
            if path.is_file():
                return path
            temp = self._temporary()
            try:
                with zipfile.ZipFile(self.zip_path) as archive:
                    captions = json.loads(archive.read('captions.json'))
                    subjects = json.loads(archive.read('objects.json'))
                    with archive.open('tokens.npy') as tokens:
                        header, _ = self._npy_header(tokens)
                shape = header.get('shape')
                if (header.get('descr') != '<u2' or not isinstance(shape, tuple)
                        or len(shape) != 2 or shape[1] != 256 or shape[0] != len(captions)
                        or len(captions) != len(subjects)):
                    raise ValueError('inconsistent atlas arrays')
                db = sqlite3.connect(temp)
                try:
                    db.execute('CREATE VIRTUAL TABLE sprites USING fts5(caption, subject)')
                    db.executemany('INSERT INTO sprites(rowid, caption, subject) VALUES (?, ?, ?)',
                                   ((i + 1, caption, subject) for i, (caption, subject)
                                    in enumerate(zip(captions, subjects))))
                    db.commit()
                finally:
                    db.close()
                os.replace(temp, path)
            finally:
                temp.unlink(missing_ok=True)
        return path

    def search(self, query: str, limit: int = 5) -> list[dict]:
        """Find a few English caption/subject matches, ranked by relevance."""
        if not isinstance(query, str):
            raise ValueError('query must be a string')
        if type(limit) is not int or not 1 <= limit <= 50:
            raise ValueError('limit must be an integer between 1 and 50')
        words = re.findall(r'[^\W_]+', query.casefold(), re.UNICODE)[:12]
        if not words:
            return []
        # Quoting each word prevents FTS syntax from being injected by a query.
        expression = ' OR '.join('"' + word + '"' for word in words)
        with sqlite3.connect(self._index()) as db:
            rows = db.execute('SELECT rowid - 1, caption, subject FROM sprites '
                              'WHERE sprites MATCH ? ORDER BY bm25(sprites, 1.0, 3.0) LIMIT ?',
                              (expression, limit)).fetchall()
        return [{'id': row[0], 'caption': row[1], 'subject': row[2]} for row in rows]

    def _tokens(self):
        path = self._base / 'tokens.npy'
        if not path.is_file():
            with self._lock():
                if not path.is_file():
                    temp = self._temporary()
                    try:
                        with zipfile.ZipFile(self.zip_path) as archive, archive.open('tokens.npy') as source, temp.open('wb') as dest:
                            shutil.copyfileobj(source, dest, length=1024 * 1024)
                        os.replace(temp, path)
                    finally:
                        temp.unlink(missing_ok=True)
        return path

    def png(self, sprite_id: int) -> bytes:
        """Return the 16×16 transparent RGBA PNG for a zero-based sprite ID."""
        if type(sprite_id) is not int or sprite_id < 0:
            raise ValueError('sprite_id must be a nonnegative integer')
        # Check the ZIP header before expanding the large array, including for invalid IDs.
        with zipfile.ZipFile(self.zip_path) as archive:
            with archive.open('tokens.npy') as stream:
                header, _ = self._npy_header(stream)
            with archive.open('palette.npy') as stream:
                palette_header, _ = self._npy_header(stream)
                palette = stream.read()
        shape = header.get('shape')
        if (header.get('descr') != '<u2' or not isinstance(shape, tuple)
                or len(shape) != 2 or shape[1] != 256 or not isinstance(shape[0], int)):
            raise ValueError('unsupported token array')
        if sprite_id >= shape[0]:
            raise ValueError('sprite_id is outside the atlas')
        pshape = palette_header.get('shape')
        if (palette_header.get('descr') != '|u1' or not isinstance(pshape, tuple)
                or len(pshape) != 2 or pshape[1] != 3 or len(palette) != pshape[0] * 3):
            raise ValueError('unsupported palette array')
        with self._tokens().open('rb') as stream:
            _, offset = self._npy_header(stream)
            stream.seek(offset + sprite_id * 512)
            data = stream.read(512)
        if len(data) != 512:
            raise ValueError('truncated token array')
        indices = struct.unpack('<256H', data)
        rows = bytearray()
        for y in range(16):
            rows.append(0)  # PNG filter: none
            for index in indices[y * 16:(y + 1) * 16]:
                if index >= pshape[0]:
                    raise ValueError('palette index outside palette')
                rows.extend(palette[index * 3:index * 3 + 3])
                rows.append(255 if index else 0)
        def chunk(kind, data):
            body = kind + data
            return struct.pack('>I', len(data)) + body + struct.pack('>I', zlib.crc32(body))
        return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 16, 16, 8, 6, 0, 0, 0))
                + chunk(b'IDAT', zlib.compress(bytes(rows))) + chunk(b'IEND', b''))
