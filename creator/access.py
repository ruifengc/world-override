"""SQLite-backed tester credentials and idempotent request accounting."""

import hashlib
import json
import secrets
import sqlite3
import time
from pathlib import Path


class AccessError(Exception):
    def __init__(self, status: int, code: str, message: str):
        super().__init__(message)
        self.status = status
        self.code = code


class AccessStore:
    # Long enough for a model call; abandoned reservations eventually free quota.
    PENDING_TTL = 15 * 60

    def __init__(self, path: Path):
        self.path = Path(path)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        with self._connect() as db:
            db.executescript("""
                CREATE TABLE IF NOT EXISTS access_keys (
                    id INTEGER PRIMARY KEY,
                    label TEXT NOT NULL,
                    token_hash TEXT NOT NULL UNIQUE,
                    quota INTEGER NOT NULL CHECK (quota >= 0),
                    expires_at INTEGER,
                    revoked INTEGER NOT NULL DEFAULT 0
                );
                CREATE TABLE IF NOT EXISTS access_requests (
                    key_id INTEGER NOT NULL REFERENCES access_keys(id),
                    request_id TEXT NOT NULL,
                    fingerprint TEXT NOT NULL,
                    reservation TEXT,
                    created_at INTEGER NOT NULL,
                    result TEXT,
                    PRIMARY KEY (key_id, request_id)
                );
            """)

    def _connect(self):
        db = sqlite3.connect(self.path, timeout=30, isolation_level=None)
        db.row_factory = sqlite3.Row
        db.execute('PRAGMA foreign_keys = ON')
        return db

    @staticmethod
    def _hash(token):
        return hashlib.sha256(token.encode('utf-8')).hexdigest()

    @staticmethod
    def _check_key(row):
        if row is None or row['revoked'] or (row['expires_at'] is not None and row['expires_at'] <= int(time.time())):
            raise AccessError(401, 'invalid_key', 'Invalid, expired, or revoked key')

    @staticmethod
    def _remaining(db, key_id, quota):
        count = db.execute('SELECT COUNT(*) FROM access_requests WHERE key_id = ?', (key_id,)).fetchone()[0]
        return quota - count

    def _expire(self, db):
        db.execute('DELETE FROM access_requests WHERE result IS NULL AND created_at <= ?',
                   (int(time.time()) - self.PENDING_TTL,))

    def issue(self, label: str, quota: int, expires_at: int | None = None) -> str:
        if not isinstance(quota, int) or isinstance(quota, bool) or quota < 0:
            raise ValueError('quota must be a non-negative integer')
        token = secrets.token_urlsafe(32)
        with self._connect() as db:
            db.execute('INSERT INTO access_keys (label, token_hash, quota, expires_at) VALUES (?, ?, ?, ?)',
                       (label, self._hash(token), quota, expires_at))
        return token

    def authenticate(self, token: str) -> dict:
        if not isinstance(token, str):
            raise AccessError(401, 'invalid_key', 'Invalid, expired, or revoked key')
        with self._connect() as db:
            db.execute('BEGIN IMMEDIATE')
            self._expire(db)
            row = db.execute('SELECT * FROM access_keys WHERE token_hash = ?', (self._hash(token),)).fetchone()
            self._check_key(row)
            return {'id': row['id'], 'label': row['label'], 'quota': row['quota'],
                    'expires_at': row['expires_at'], 'remaining': self._remaining(db, row['id'], row['quota'])}

    def reserve(self, key_id: int, request_id: str, fingerprint: str) -> dict:
        if not isinstance(request_id, str) or not request_id or not isinstance(fingerprint, str) or not fingerprint:
            raise AccessError(400, 'invalid_request', 'Request ID and fingerprint are required')
        with self._connect() as db:
            db.execute('BEGIN IMMEDIATE')
            self._expire(db)
            key = db.execute('SELECT * FROM access_keys WHERE id = ?', (key_id,)).fetchone()
            self._check_key(key)
            old = db.execute('SELECT * FROM access_requests WHERE key_id = ? AND request_id = ?', (key_id, request_id)).fetchone()
            remaining = self._remaining(db, key_id, key['quota'])
            if old is not None:
                if old['fingerprint'] != fingerprint:
                    raise AccessError(409, 'request_mismatch', 'Request ID was already used for a different request')
                if old['result'] is None:
                    raise AccessError(409, 'request_pending', 'Request is already in progress')
                return {'state': 'replay', 'result': json.loads(old['result']), 'remaining': remaining}
            if remaining <= 0:
                raise AccessError(429, 'quota_exhausted', 'Request quota exhausted')
            reservation = secrets.token_urlsafe(24)
            db.execute('INSERT INTO access_requests VALUES (?, ?, ?, ?, ?, NULL)',
                       (key_id, request_id, fingerprint, reservation, int(time.time())))
            return {'state': 'reserved', 'remaining': remaining - 1, 'reservation': reservation}

    def complete(self, key_id: int, request_id: str, reservation: str, result: dict) -> None:
        serialized = json.dumps(result, ensure_ascii=False, allow_nan=False)
        if not isinstance(result, dict):
            raise ValueError('result must be a dictionary')
        with self._connect() as db:
            db.execute('BEGIN IMMEDIATE')
            self._expire(db)
            cursor = db.execute('UPDATE access_requests SET result = ?, reservation = NULL WHERE key_id = ? AND request_id = ? AND reservation = ? AND result IS NULL',
                                (serialized, key_id, request_id, reservation))
            if cursor.rowcount != 1:
                raise AccessError(409, 'reservation_lost', 'Reservation is no longer active')

    def release(self, key_id: int, request_id: str, reservation: str) -> None:
        with self._connect() as db:
            db.execute('DELETE FROM access_requests WHERE key_id = ? AND request_id = ? AND reservation = ? AND result IS NULL',
                       (key_id, request_id, reservation))

    def revoke(self, key_id: int):
        with self._connect() as db:
            if db.execute('UPDATE access_keys SET revoked = 1 WHERE id = ?', (key_id,)).rowcount != 1:
                raise AccessError(404, 'key_not_found', 'Key not found')

    def topup(self, key_id: int, amount: int):
        if not isinstance(amount, int) or isinstance(amount, bool) or amount <= 0:
            raise ValueError('amount must be a positive integer')
        with self._connect() as db:
            if db.execute('UPDATE access_keys SET quota = quota + ? WHERE id = ?', (amount, key_id)).rowcount != 1:
                raise AccessError(404, 'key_not_found', 'Key not found')

    def list_keys(self):
        with self._connect() as db:
            db.execute('BEGIN IMMEDIATE')
            self._expire(db)
            rows = db.execute('SELECT id, label, quota, expires_at, revoked FROM access_keys ORDER BY id').fetchall()
            return [dict(row, remaining=self._remaining(db, row['id'], row['quota'])) for row in rows]
