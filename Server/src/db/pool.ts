import pg from "pg";
import type { Pool } from "pg";

export type { Pool };

export interface CreatePoolOptions {
  readonly max?: number;
  readonly statementTimeoutMs?: number;
  readonly applicationName?: string;
  /** Receives a sanitized error code from idle clients. */
  readonly onError?: (code: string) => void;
}

export function createPool(
  databaseUrl: string,
  options: CreatePoolOptions = {}
): Pool {
  const pool = new pg.Pool({
    connectionString: databaseUrl,
    max: options.max ?? 5,
    connectionTimeoutMillis: 3_000,
    idleTimeoutMillis: 30_000,
    statement_timeout: options.statementTimeoutMs ?? 5_000,
    application_name: options.applicationName ?? "doki-hub"
  });
  // pg emits idle-client errors; without a listener Node terminates the
  // process. Never log the error object (it can contain connection details).
  pool.on("error", (error) => {
    const code =
      typeof error === "object" && error !== null && "code" in error
        ? String((error as { code?: unknown }).code)
        : "UNKNOWN";
    if (options.onError !== undefined) {
      options.onError(code);
    } else {
      console.error("[doki-hub] idle database client error", code);
    }
  });
  return pool;
}

export async function closePool(pool: Pool): Promise<void> {
  await pool.end();
}
