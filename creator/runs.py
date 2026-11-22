"""Durable, tester-scoped history for creator previews and confirmations."""

import json
import re
import sqlite3
from pathlib import Path
from uuid import uuid4

from .access import AccessError


def validate_run_id(run_id: str) -> str:
    if not isinstance(run_id, str) or not re.fullmatch(r'[0-9a-f]{32}', run_id):
        raise AccessError(400, 'invalid_run_id', 'Run ID must be 32 lowercase hexadecimal characters')
    return run_id


class RunStore:
    MAX_PENDING_DELIVERIES = 12
    CONFIRMATION_PAGE_SIZE = 16

    def __init__(self, path: Path):
        self.path = Path(path)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        with self._connect() as db:
            db.execute('BEGIN IMMEDIATE')
            db.execute('''CREATE TABLE IF NOT EXISTS creator_run_entries (
                sequence INTEGER PRIMARY KEY,
                key_id INTEGER NOT NULL,
                run_id TEXT NOT NULL,
                request_id TEXT NOT NULL,
                prompt TEXT NOT NULL,
                result TEXT NOT NULL,
                state TEXT NOT NULL CHECK (state IN ('preview', 'declined', 'accepted')),
                UNIQUE (key_id, run_id, request_id)
            )''')
            db.execute('CREATE INDEX IF NOT EXISTS creator_run_history ON creator_run_entries (key_id, run_id, sequence)')
            db.execute("""CREATE TABLE IF NOT EXISTS creator_delivery_targets (
                key_id INTEGER NOT NULL,
                run_id TEXT NOT NULL,
                registered_at INTEGER NOT NULL DEFAULT (unixepoch()),
                PRIMARY KEY (key_id, run_id)
            )""")
            columns = {row["name"] for row in db.execute("PRAGMA table_info(creator_delivery_targets)")}
            if "capabilities" not in columns:
                db.execute("ALTER TABLE creator_delivery_targets ADD COLUMN capabilities TEXT")
            db.execute('''CREATE TABLE IF NOT EXISTS creator_trial_entries (
                sequence INTEGER PRIMARY KEY,
                key_id INTEGER NOT NULL,
                run_id TEXT NOT NULL,
                request_id TEXT NOT NULL,
                attempt_id TEXT NOT NULL,
                challenge_name TEXT NOT NULL,
                total INTEGER NOT NULL,
                cleared INTEGER NOT NULL,
                collected INTEGER NOT NULL,
                elapsed_ms INTEGER NOT NULL,
                UNIQUE (key_id, run_id, attempt_id)
            )''')
            db.execute('CREATE INDEX IF NOT EXISTS creator_trial_history ON creator_trial_entries (key_id, run_id, sequence)')
            self._migrate_confirmations(db)

    @staticmethod
    def _migrate_confirmations(db: sqlite3.Connection) -> None:
        if db.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'creator_run_confirmations'").fetchone():
            return
        db.execute('''CREATE TABLE creator_run_confirmations (
            key_id INTEGER NOT NULL,
            run_id TEXT NOT NULL,
            revision INTEGER NOT NULL,
            request_id TEXT NOT NULL,
            PRIMARY KEY (key_id, run_id, revision),
            UNIQUE (key_id, run_id, request_id)
        )''')
        # Legacy records only preserve quote order.
        db.execute('''INSERT INTO creator_run_confirmations (key_id, run_id, revision, request_id)
            SELECT key_id, run_id, ROW_NUMBER() OVER (PARTITION BY key_id, run_id ORDER BY sequence), request_id
            FROM creator_run_entries WHERE state = 'accepted' ''')

    def _connect(self):
        db = sqlite3.connect(self.path, timeout=30)
        db.row_factory = sqlite3.Row
        return db

    def deliveries(self, key_id: int, run_id: str, context=None) -> list[dict]:
        validate_run_id(run_id)
        with self._connect() as db:
            db.execute('INSERT OR IGNORE INTO creator_delivery_targets (key_id, run_id) VALUES (?, ?)',
                       (key_id, run_id))
            if context is not None:
                db.execute("UPDATE creator_delivery_targets SET capabilities = ? WHERE key_id = ? AND run_id = ?",
                           (json.dumps(context), key_id, run_id))
            accept_recipes = bool(context and context.get("recipe_deliveries"))
            rows = db.execute("""SELECT request_id, result FROM creator_run_entries
                WHERE key_id = ? AND run_id = ? AND state = 'preview'
                AND json_extract(result, '$.source') = 'delivery'
                AND (? OR json_type(result, '$.plan.challenge') = 'object')
                ORDER BY sequence DESC LIMIT ?""", (key_id, run_id, accept_recipes, self.MAX_PENDING_DELIVERIES)).fetchall()
        messages = []
        for row in rows:
            quote = json.loads(row["result"])
            if "challenge" in quote["plan"]:
                messages.append({"id": row["request_id"], "spec": quote["plan"]["challenge"]})
            else:
                messages.append({"id": row["request_id"], "rewrite": quote})
        return messages

    def recipe_delivery_context(self, key_id: int, run_id: str) -> dict:
        validate_run_id(run_id)
        with self._connect() as db:
            row = db.execute("""SELECT d.capabilities FROM creator_delivery_targets d JOIN access_keys k ON k.id = d.key_id
                WHERE d.key_id = ? AND d.run_id = ? AND k.revoked = 0
                AND (k.expires_at IS NULL OR k.expires_at > unixepoch())""", (key_id, run_id)).fetchone()
        context = json.loads(row["capabilities"]) if row is not None and row["capabilities"] else {}
        if not context.get("recipe_deliveries"):
            raise AccessError(409, "recipe_delivery_unavailable", "Open this save in a client that supports recipe deliveries")
        return context

    def delivery_targets(self, key_id: int) -> list[dict]:
        with self._connect() as db:
            rows = db.execute("""SELECT target.run_id, target.registered_at
                FROM creator_delivery_targets AS target JOIN access_keys AS key ON target.key_id = key.id
                WHERE target.key_id = ? AND key.revoked = 0
                AND (key.expires_at IS NULL OR key.expires_at > unixepoch())
                ORDER BY target.registered_at DESC, target.run_id""", (key_id,)).fetchall()
        return [dict(row) for row in rows]

    def queue_delivery(self, key_id: int, run_id: str, plan: dict, *, recipe_sprites=None, prompt="造物者投递") -> str:
        validate_run_id(run_id)
        request_id = uuid4().hex
        result = {'state': 'preview', 'source': 'delivery', 'cost': 0, 'plan': plan}
        if recipe_sprites is not None:
            result['recipe_sprites'] = recipe_sprites
        encoded = json.dumps(result, ensure_ascii=False, sort_keys=True, allow_nan=False)
        with self._connect() as db:
            db.execute('BEGIN IMMEDIATE')
            target = db.execute("""SELECT 1 FROM creator_delivery_targets AS target
                JOIN access_keys AS key ON target.key_id = key.id
                WHERE target.key_id = ? AND target.run_id = ? AND key.revoked = 0
                AND (key.expires_at IS NULL OR key.expires_at > unixepoch())""", (key_id, run_id)).fetchone()
            if target is None:
                raise AccessError(404, 'delivery_target_missing', 'No active delivery inbox for this key and run')
            pending = db.execute("""SELECT count(*) FROM creator_run_entries
                WHERE key_id = ? AND run_id = ? AND state = 'preview' AND json_extract(result, '$.source') = 'delivery'""",
                (key_id, run_id)).fetchone()[0]
            if pending >= self.MAX_PENDING_DELIVERIES:
                raise AccessError(409, 'delivery_inbox_full', 'Delivery inbox is full')
            db.execute("""INSERT INTO creator_run_entries
                (key_id, run_id, request_id, prompt, result, state) VALUES (?, ?, ?, ?, ?, 'preview')""",
                (key_id, run_id, request_id, prompt, encoded))
        return request_id

    @staticmethod
    def _summary(result):
        plan = result.get('plan')
        if not isinstance(plan, dict):
            return None
        summary = {'kind': plan.get('kind'), 'name': plan.get('name')}
        if plan.get('kind') == 'rewrite':
            light = plan.get('light')
            if light:
                summary['light'] = dict(light)
            summary['stats'] = [{'stat': item['stat'], 'steps': item['steps']} for item in plan.get('stats', [])]
            summary['buffs'] = plan.get('buffs', [])
            summary['spawns'] = plan.get('spawns', [])
            if 'recipe' in plan:
                summary['recipe'] = plan['recipe']
            if 'diy' in plan:
                summary['diy'] = plan['diy']
            if 'entity' in plan:
                summary['entity'] = plan['entity']
            if 'challenge' in plan:
                summary['challenge'] = plan['challenge']
        elif plan.get('kind') == 'light':
            summary.update(plan)
        return summary

    def context(self, key_id: int, run_id: str, accepted_only=False, limit=8) -> list[dict]:
        validate_run_id(run_id)
        with self._connect() as db:
            rows = db.execute('''SELECT request_id, prompt, result, state FROM creator_run_entries
                WHERE key_id = ? AND run_id = ? AND (? = 0 OR state = 'accepted')
                ORDER BY sequence DESC LIMIT ?''', (key_id, run_id, accepted_only, limit)).fetchall()
        entries = []
        for row in reversed(rows):
            result = json.loads(row['result'])
            entry = {'request_id': row['request_id'], 'prompt': row['prompt'], 'state': row['state'],
                     'plan': self._summary(result), 'cost': result.get('cost')}
            if result.get('source') == 'delivery':
                entry['source'] = 'delivery'
            if row['state'] == 'declined':
                entry['reason'] = result.get('reason', '')
            entries.append(entry)
        return entries

    def record(self, key_id: int, run_id: str, request_id: str, prompt: str, result: dict):
        validate_run_id(run_id)
        if not isinstance(request_id, str) or not request_id or not isinstance(prompt, str) or not isinstance(result, dict):
            raise ValueError('Invalid run entry')
        state = result.get('state')
        if state not in ('preview', 'declined'):
            raise ValueError('Expected a validated preview or declined result')
        encoded = json.dumps(result, ensure_ascii=False, sort_keys=True, allow_nan=False)
        with self._connect() as db:
            db.execute('BEGIN IMMEDIATE')
            old = db.execute('SELECT prompt, result FROM creator_run_entries WHERE key_id = ? AND run_id = ? AND request_id = ?',
                             (key_id, run_id, request_id)).fetchone()
            if old:
                if old['prompt'] != prompt or old['result'] != encoded:
                    raise AccessError(409, 'request_mismatch', 'Request ID was already recorded with different content')
                return
            db.execute('INSERT INTO creator_run_entries (key_id, run_id, request_id, prompt, result, state) VALUES (?, ?, ?, ?, ?, ?)',
                       (key_id, run_id, request_id, prompt, encoded, state))

    def confirm(self, key_id: int, run_id: str, request_id: str) -> dict:
        validate_run_id(run_id)
        with self._connect() as db:
            db.execute('BEGIN IMMEDIATE')
            row = db.execute('SELECT result, state FROM creator_run_entries WHERE key_id = ? AND run_id = ? AND request_id = ?',
                             (key_id, run_id, request_id)).fetchone()
            if row is None:
                raise AccessError(404, 'quote_not_found', 'Quote not found in this run')
            if row['state'] == 'declined':
                raise AccessError(409, 'quote_declined', 'A declined quote cannot be accepted')
            if row['state'] == 'preview':
                db.execute("UPDATE creator_run_entries SET state = 'accepted' WHERE key_id = ? AND run_id = ? AND request_id = ?",
                           (key_id, run_id, request_id))
                db.execute('''INSERT INTO creator_run_confirmations (key_id, run_id, revision, request_id)
                    SELECT ?, ?, COALESCE(MAX(revision), 0) + 1, ? FROM creator_run_confirmations
                    WHERE key_id = ? AND run_id = ?''', (key_id, run_id, request_id, key_id, run_id))
            revision = db.execute('''SELECT revision FROM creator_run_confirmations
                WHERE key_id = ? AND run_id = ? AND request_id = ?''', (key_id, run_id, request_id)).fetchone()['revision']
            return {**json.loads(row['result']), 'state': 'accepted', 'run_revision': revision}

    def confirmed_rewrites(self, key_id: int, run_id: str, after: int = 0) -> dict:
        validate_run_id(run_id)
        with self._connect() as db:
            db.execute('BEGIN')
            found = db.execute('''SELECT 1 FROM creator_run_entries WHERE key_id = ? AND run_id = ?
                UNION ALL SELECT 1 FROM creator_delivery_targets WHERE key_id = ? AND run_id = ? LIMIT 1''',
                               (key_id, run_id, key_id, run_id)).fetchone()
            if found is None:
                raise AccessError(404, 'run_not_found', 'No such run for this key')
            rows = db.execute('''SELECT c.revision, c.request_id, q.result FROM creator_run_confirmations AS c
                JOIN creator_run_entries AS q USING (key_id, run_id, request_id)
                WHERE c.key_id = ? AND c.run_id = ? AND c.revision > ?
                ORDER BY c.revision LIMIT ?''', (key_id, run_id, after, self.CONFIRMATION_PAGE_SIZE + 1)).fetchall()
        commits = [{"revision": row["revision"], "request_id": row["request_id"],
                    "quote": {**json.loads(row["result"]), "state": "accepted"}}
                   for row in rows[:self.CONFIRMATION_PAGE_SIZE]]
        return {"run_id": run_id, "confirmed_rewrites": commits,
                "next_after": commits[-1]["revision"] if commits else after,
                "has_more": len(rows) > self.CONFIRMATION_PAGE_SIZE}

    def record_trial(self, key_id: int, run_id: str, request_id: str, attempt_id: str,
                     cleared: bool, collected: int, elapsed_ms: int) -> None:
        validate_run_id(run_id)
        if (not isinstance(request_id, str) or not request_id or not isinstance(attempt_id, str)
                or not attempt_id or len(attempt_id) > 128 or type(cleared) is not bool
                or type(collected) is not int or type(elapsed_ms) is not int
                or not 0 <= elapsed_ms <= 86400000):
            raise AccessError(400, 'invalid_trial', 'Invalid challenge trial')
        with self._connect() as db:
            db.execute('BEGIN IMMEDIATE')
            quote = db.execute('SELECT state, result FROM creator_run_entries WHERE key_id = ? AND run_id = ? AND request_id = ?',
                               (key_id, run_id, request_id)).fetchone()
            if quote is None:
                raise AccessError(404, 'quote_not_found', 'Quote not found in this run')
            plan = json.loads(quote['result']).get('plan')
            challenge = plan.get('challenge') if isinstance(plan, dict) else None
            if quote['state'] != 'accepted' or not isinstance(challenge, dict):
                raise AccessError(400, 'invalid_trial', 'An accepted challenge quote is required')
            if 'stages' in challenge:
                total = len(challenge['stages'])
            elif 'waves' in challenge:
                total = sum(sum(wave.values()) for wave in challenge['waves'])
            else:
                total = len(challenge['steps'])
            if ('environment' not in challenge and elapsed_ms > (100000 if 'stages' in challenge else 60000)
                    or not 0 <= collected <= total or (cleared and collected != total)):
                raise AccessError(400, 'invalid_trial', 'Invalid challenge outcome')
            old = db.execute('SELECT request_id, cleared, collected, elapsed_ms FROM creator_trial_entries WHERE key_id = ? AND run_id = ? AND attempt_id = ?',
                             (key_id, run_id, attempt_id)).fetchone()
            if old:
                if (old['request_id'], old['cleared'], old['collected'], old['elapsed_ms']) != (request_id, int(cleared), collected, elapsed_ms):
                    raise AccessError(409, 'trial_mismatch', 'Attempt ID was already used for a different trial')
                return
            db.execute('''INSERT INTO creator_trial_entries
                (key_id, run_id, request_id, attempt_id, challenge_name, total, cleared, collected, elapsed_ms)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)''',
                (key_id, run_id, request_id, attempt_id, challenge['name'], total, int(cleared), collected, elapsed_ms))

    def trials(self, key_id: int, run_id: str) -> list[dict]:
        validate_run_id(run_id)
        with self._connect() as db:
            rows = db.execute('''SELECT trial.request_id, trial.attempt_id, trial.challenge_name, trial.collected,
                trial.total, trial.cleared, trial.elapsed_ms,
                CASE WHEN json_type(quote.result, '$.plan.challenge.stages') = 'array' THEN 'stages'
                    WHEN json_type(quote.result, '$.plan.challenge.waves') = 'array' THEN 'enemies'
                    ELSE 'beacons' END AS objective
                FROM creator_trial_entries AS trial
                JOIN creator_run_entries AS quote USING (key_id, run_id, request_id)
                WHERE trial.key_id = ? AND trial.run_id = ?
                ORDER BY trial.sequence DESC LIMIT 8''', (key_id, run_id)).fetchall()
        return [{**dict(row), 'cleared': bool(row['cleared'])} for row in reversed(rows)]
