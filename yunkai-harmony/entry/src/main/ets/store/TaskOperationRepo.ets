import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { Db } from './Db';
import {
  ActionReceiptState,
  BusinessActionReceipt,
  TaskOperationState
} from '../service/protocol/Protocols';

export interface TaskOperationRecord {
  opId: string;
  planId: string;
  stepIndex: number;
  targetBundle: string;
  actionType: string;
  state: TaskOperationState;
  idempotencyKey: string;
  createdAt: number;
  updatedAt: number;
}

export class TaskOperationRepo {
  private static recoveryPromise: Promise<number> | null = null;
  private static recoveryCompleted: boolean = false;

  static async ensureRecovered(ctx: common.Context): Promise<number> {
    if (TaskOperationRepo.recoveryCompleted) {
      return 0;
    }
    if (TaskOperationRepo.recoveryPromise !== null) {
      return await TaskOperationRepo.recoveryPromise;
    }
    const task = TaskOperationRepo.recoverCrashedToUnknown(ctx).then((count: number): number => {
      TaskOperationRepo.recoveryCompleted = true;
      return count;
    }).catch((e: Error): number => {
      TaskOperationRepo.recoveryPromise = null;
      throw e;
    });
    TaskOperationRepo.recoveryPromise = task;
    return await task;
  }

  static resetRecoveryGateForTest(): void {
    TaskOperationRepo.recoveryPromise = null;
    TaskOperationRepo.recoveryCompleted = false;
  }

  static async arm(ctx: common.Context, op: TaskOperationRecord): Promise<void> {
    const store = await Db.get(ctx);
    const now = Date.now();
    await store.executeSql(
      `INSERT OR REPLACE INTO task_operations (op_id, plan_id, step_index, target_bundle, action_type, state, idempotency_key, created_at, updated_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      [
        op.opId,
        op.planId,
        op.stepIndex,
        op.targetBundle,
        op.actionType,
        op.state,
        op.idempotencyKey,
        op.createdAt > 0 ? op.createdAt : now,
        now
      ]
    );
  }

  static async transition(ctx: common.Context, opId: string, state: TaskOperationState): Promise<void> {
    const store = await Db.get(ctx);
    await store.executeSql(
      'UPDATE task_operations SET state = ?, updated_at = ? WHERE op_id = ?',
      [state, Date.now(), opId]
    );
  }

  // In-flight operations left open across a process kill/crash MUST lock into UNKNOWN and never auto-replay.
  static async recoverCrashedToUnknown(ctx: common.Context): Promise<number> {
    const store = await Db.get(ctx);
    let count = 0;
    store.beginTransaction();
    try {
      const rs = await store.querySql(
        `SELECT COUNT(*) AS c FROM task_operations WHERE state IN ('PENDING', 'ACCEPTED', 'LANDED')`
      );
      try {
        if (rs.goToNextRow()) {
          count = rs.getLong(rs.getColumnIndex('c'));
        }
      } finally {
        rs.close();
      }
      if (count > 0) {
        await store.executeSql(
          `UPDATE task_operations SET state = 'UNKNOWN', updated_at = ? WHERE state IN ('PENDING', 'ACCEPTED', 'LANDED')`,
          [Date.now()]
        );
      }
      store.commit();
      return count;
    } catch (e) {
      store.rollBack();
      throw e as Error;
    }
  }

  static async listUnknown(ctx: common.Context): Promise<TaskOperationRecord[]> {
    const store = await Db.get(ctx);
    const rs = await store.querySql(
      `SELECT op_id, plan_id, step_index, target_bundle, action_type, state, idempotency_key, created_at, updated_at
       FROM task_operations WHERE state = 'UNKNOWN' ORDER BY updated_at DESC`
    );
    const out: TaskOperationRecord[] = [];
    try {
      while (rs.goToNextRow()) {
        out.push(TaskOperationRepo.rowFromRs(rs));
      }
    } finally {
      rs.close();
    }
    return out;
  }

  static async getById(ctx: common.Context, opId: string): Promise<TaskOperationRecord | null> {
    const store = await Db.get(ctx);
    const rs = await store.querySql(
      `SELECT op_id, plan_id, step_index, target_bundle, action_type, state, idempotency_key, created_at, updated_at
       FROM task_operations WHERE op_id = ?`,
      [opId]
    );
    let out: TaskOperationRecord | null = null;
    try {
      if (rs.goToNextRow()) {
        out = TaskOperationRepo.rowFromRs(rs);
      }
    } finally {
      rs.close();
    }
    return out;
  }

  static async findByIdempotencyKey(ctx: common.Context, idempotencyKey: string): Promise<TaskOperationRecord | null> {
    if (idempotencyKey.trim() === '') {
      return null;
    }
    const store = await Db.get(ctx);
    const rs = await store.querySql(
      `SELECT op_id, plan_id, step_index, target_bundle, action_type, state, idempotency_key, created_at, updated_at
       FROM task_operations WHERE idempotency_key = ? ORDER BY updated_at DESC LIMIT 1`,
      [idempotencyKey]
    );
    let out: TaskOperationRecord | null = null;
    try {
      if (rs.goToNextRow()) {
        out = TaskOperationRepo.rowFromRs(rs);
      }
    } finally {
      rs.close();
    }
    return out;
  }

  static async isLocked(ctx: common.Context): Promise<boolean> {
    const store = await Db.get(ctx);
    const rs = await store.querySql(`SELECT 1 AS hit FROM task_operations WHERE state = 'UNKNOWN' LIMIT 1`);
    try {
      return rs.goToNextRow();
    } finally {
      rs.close();
    }
  }

  static async resolveUnknown(ctx: common.Context, opId: string): Promise<void> {
    const store = await Db.get(ctx);
    await store.executeSql(
      `UPDATE task_operations SET state = 'RESOLVED', updated_at = ? WHERE op_id = ? AND state = 'UNKNOWN'`,
      [Date.now(), opId]
    );
  }

  static async resolveAllUnknown(ctx: common.Context): Promise<number> {
    const store = await Db.get(ctx);
    let count = 0;
    store.beginTransaction();
    try {
      const rs = await store.querySql(
        `SELECT COUNT(*) AS c FROM task_operations WHERE state IN ('PENDING', 'ACCEPTED', 'LANDED', 'UNKNOWN')`
      );
      try {
        if (rs.goToNextRow()) {
          count = rs.getLong(rs.getColumnIndex('c'));
        }
      } finally {
        rs.close();
      }
      if (count > 0) {
        await store.executeSql(
          `UPDATE task_operations SET state = 'RESOLVED', updated_at = ? WHERE state IN ('PENDING', 'ACCEPTED', 'LANDED', 'UNKNOWN')`,
          [Date.now()]
        );
      }
      store.commit();
      return count;
    } catch (e) {
      store.rollBack();
      throw e as Error;
    }
  }

  static async deleteByPlanId(ctx: common.Context, planId: string): Promise<void> {
    const store = await Db.get(ctx);
    await store.executeSql('DELETE FROM task_operations WHERE plan_id = ?', [planId]);
    await store.executeSql('DELETE FROM action_receipts WHERE plan_id = ?', [planId]);
  }

  static async deleteByOpId(ctx: common.Context, opId: string): Promise<void> {
    const store = await Db.get(ctx);
    await store.executeSql('DELETE FROM task_operations WHERE op_id = ?', [opId]);
    await store.executeSql('DELETE FROM action_receipts WHERE op_id = ?', [opId]);
  }

  static async recordReceipt(ctx: common.Context, receipt: BusinessActionReceipt): Promise<number> {
    const store = await Db.get(ctx);
    const bucket: relationalStore.ValuesBucket = {
      'op_id': receipt.opId,
      'plan_id': receipt.planId,
      'step_index': receipt.stepIndex,
      'track': receipt.track,
      'action_type': receipt.actionType,
      'target_bundle': receipt.targetBundle,
      'receipt_state': receipt.receiptState,
      'detail': receipt.detail,
      'created_at': receipt.createdAt > 0 ? receipt.createdAt : Date.now()
    };
    return await store.insert('action_receipts', bucket);
  }

  static async listReceipts(ctx: common.Context, planId: string): Promise<BusinessActionReceipt[]> {
    const store = await Db.get(ctx);
    const rs = await store.querySql(
      `SELECT op_id, plan_id, step_index, track, action_type, target_bundle, receipt_state, detail, created_at
       FROM action_receipts WHERE plan_id = ? ORDER BY id ASC`,
      [planId]
    );
    const out: BusinessActionReceipt[] = [];
    try {
      while (rs.goToNextRow()) {
        const trackRaw = rs.getString(rs.getColumnIndex('track'));
        out.push({
          opId: rs.getString(rs.getColumnIndex('op_id')),
          planId: rs.getString(rs.getColumnIndex('plan_id')),
          stepIndex: rs.getLong(rs.getColumnIndex('step_index')),
          track: trackRaw === 'UI_ENHANCED' ? 'UI_ENHANCED' : 'BUSINESS',
          actionType: rs.getString(rs.getColumnIndex('action_type')),
          targetBundle: rs.getString(rs.getColumnIndex('target_bundle')),
          receiptState: rs.getString(rs.getColumnIndex('receipt_state')) as ActionReceiptState,
          detail: rs.getString(rs.getColumnIndex('detail')),
          createdAt: rs.getLong(rs.getColumnIndex('created_at'))
        });
      }
    } finally {
      rs.close();
    }
    return out;
  }

  private static rowFromRs(rs: relationalStore.ResultSet): TaskOperationRecord {
    return {
      opId: rs.getString(rs.getColumnIndex('op_id')),
      planId: rs.getString(rs.getColumnIndex('plan_id')),
      stepIndex: rs.getLong(rs.getColumnIndex('step_index')),
      targetBundle: rs.getString(rs.getColumnIndex('target_bundle')),
      actionType: rs.getString(rs.getColumnIndex('action_type')),
      state: rs.getString(rs.getColumnIndex('state')) as TaskOperationState,
      idempotencyKey: rs.getString(rs.getColumnIndex('idempotency_key')),
      createdAt: rs.getLong(rs.getColumnIndex('created_at')),
      updatedAt: rs.getLong(rs.getColumnIndex('updated_at'))
    };
  }
}
