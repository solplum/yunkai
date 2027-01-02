// 数据库单例：yunkai.db schema v4（conversations / messages / skills / core_blocks / archival / task_state / task_operations / action_receipts）
import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { ReplyKind } from '../service/HtmlGuard';

export class Db {
  private static store: relationalStore.RdbStore | null = null;
  private static initPromise: Promise<relationalStore.RdbStore> | null = null;
  static readonly SCHEMA_VERSION: number = 4;

  static async get(ctx: common.Context): Promise<relationalStore.RdbStore> {
    if (Db.store !== null) { return Db.store; }
    if (Db.initPromise !== null) { return await Db.initPromise; }
    const task = Db.openAndMigrate(ctx).then((s: relationalStore.RdbStore): relationalStore.RdbStore => {
      Db.store = s;
      return s;
    }).catch((err: Error): relationalStore.RdbStore => {
      Db.initPromise = null;
      throw err;
    });
    Db.initPromise = task;
    return await task;
  }

  private static async openAndMigrate(ctx: common.Context): Promise<relationalStore.RdbStore> {
    const cfg: relationalStore.StoreConfig = {
      name: 'yunkai.db',
      securityLevel: relationalStore.SecurityLevel.S1
    };
    const s = await relationalStore.getRdbStore(ctx, cfg);
    await s.executeSql(`CREATE TABLE IF NOT EXISTS conversations (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL)`);
    await s.executeSql(`CREATE TABLE IF NOT EXISTS messages (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      conversation_id INTEGER NOT NULL,
      role TEXT NOT NULL,
      content TEXT NOT NULL,
      plain TEXT NOT NULL DEFAULT '',
      turn_no INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL)`);
    await s.executeSql(`CREATE TABLE IF NOT EXISTS skills (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT UNIQUE,
      description TEXT,
      content TEXT,
      builtin INTEGER DEFAULT 0)`);
    await Db.execIgnoreExisting(s, `ALTER TABLE messages ADD COLUMN kind TEXT`);

    await s.executeSql(`CREATE TABLE IF NOT EXISTS core_blocks (
      name TEXT NOT NULL PRIMARY KEY,
      content TEXT NOT NULL DEFAULT '',
      updated_at INTEGER NOT NULL)`);
    await s.executeSql(`CREATE TABLE IF NOT EXISTS archival (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      content TEXT NOT NULL,
      type TEXT NOT NULL DEFAULT 'fact',
      source TEXT NOT NULL DEFAULT 'agent',
      hit_count INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL)`);
    await s.executeSql(`CREATE TABLE IF NOT EXISTS task_state (
      conversation_id INTEGER NOT NULL PRIMARY KEY,
      trace_json TEXT NOT NULL,
      step_used INTEGER NOT NULL,
      updated_at INTEGER NOT NULL)`);
    await Db.execIgnoreExisting(s, `ALTER TABLE conversations ADD COLUMN summary TEXT`);
    await Db.execIgnoreExisting(s, `ALTER TABLE conversations ADD COLUMN summarized_until_turn INTEGER NOT NULL DEFAULT 0`);

    // schema v4：skills 自进化字段 + task_operations（崩溃锁 UNKNOWN）+ action_receipts（三态回执）
    await Db.execIgnoreExisting(s, `ALTER TABLE skills ADD COLUMN status TEXT NOT NULL DEFAULT 'active'`);
    await Db.execIgnoreExisting(s, `ALTER TABLE skills ADD COLUMN source TEXT NOT NULL DEFAULT 'manual'`);
    await Db.execIgnoreExisting(s, `ALTER TABLE skills ADD COLUMN target_bundle TEXT NOT NULL DEFAULT ''`);
    await Db.execIgnoreExisting(s, `ALTER TABLE skills ADD COLUMN replay_spec_json TEXT NOT NULL DEFAULT ''`);
    await s.executeSql(`UPDATE skills SET source = 'builtin' WHERE builtin = 1 AND source = 'manual'`);

    await s.executeSql(`CREATE TABLE IF NOT EXISTS task_operations (
      op_id TEXT NOT NULL PRIMARY KEY,
      plan_id TEXT NOT NULL,
      step_index INTEGER NOT NULL,
      target_bundle TEXT NOT NULL DEFAULT '',
      action_type TEXT NOT NULL,
      state TEXT NOT NULL,
      idempotency_key TEXT NOT NULL DEFAULT '',
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL)`);
    await s.executeSql(`CREATE INDEX IF NOT EXISTS idx_task_ops_idemp ON task_operations(idempotency_key)`);
    await s.executeSql(`CREATE INDEX IF NOT EXISTS idx_task_ops_state ON task_operations(state)`);
    await s.executeSql(`CREATE INDEX IF NOT EXISTS idx_archival_created ON archival(created_at)`);
    await s.executeSql(`CREATE INDEX IF NOT EXISTS idx_messages_conv_id ON messages(conversation_id, id)`);
    await s.executeSql(`CREATE INDEX IF NOT EXISTS idx_messages_created ON messages(created_at)`);
    await s.executeSql(`CREATE TABLE IF NOT EXISTS action_receipts (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      op_id TEXT NOT NULL,
      plan_id TEXT NOT NULL,
      step_index INTEGER NOT NULL,
      track TEXT NOT NULL,
      action_type TEXT NOT NULL,
      target_bundle TEXT NOT NULL DEFAULT '',
      receipt_state TEXT NOT NULL,
      detail TEXT NOT NULL DEFAULT '',
      created_at INTEGER NOT NULL)`);
    await s.executeSql(`CREATE INDEX IF NOT EXISTS idx_action_receipts_plan ON action_receipts(plan_id)`);

    await Db.backfillKinds(s);
    return s;
  }

  private static async execIgnoreExisting(s: relationalStore.RdbStore, sql: string): Promise<void> {
    try {
      await s.executeSql(sql);
    } catch (_err) {
      // Column already exists during idempotent upgrade.
    }
  }

  private static async backfillKinds(s: relationalStore.RdbStore): Promise<void> {
    const rs = await s.querySql(`SELECT id, role, content FROM messages WHERE kind IS NULL`);
    const ids: number[] = [];
    const kinds: string[] = [];
    try {
      while (rs.goToNextRow()) {
        const role: string = rs.getString(rs.getColumnIndex('role'));
        const content: string = rs.getString(rs.getColumnIndex('content'));
        ids.push(rs.getLong(rs.getColumnIndex('id')));
        kinds.push(role === 'assistant' ? ReplyKind.detect(content) : ReplyKind.TEXT);
      }
    } finally {
      rs.close();
    }
    if (ids.length === 0) { return; }
    s.beginTransaction();
    try {
      for (let i = 0; i < ids.length; i++) {
        const bucket: relationalStore.ValuesBucket = { 'kind': kinds[i] };
        const pred = new relationalStore.RdbPredicates('messages');
        pred.equalTo('id', ids[i]);
        await s.update(bucket, pred);
      }
      s.commit();
    } catch (e) {
      s.rollBack();
      throw e as Error;
    }
  }
}
