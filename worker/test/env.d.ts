declare namespace Cloudflare {
  interface Env {
    DB: D1Database;
    CLAUDE_KEY: string;
    APP_KEY: string;
    TEST_MIGRATIONS: import("cloudflare:test").D1Migration[];
  }
}
