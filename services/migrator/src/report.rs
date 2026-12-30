use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TableMigrationReport {
    pub source: String,
    pub table: String,
    pub source_rows: usize,
    pub skipped_rows: usize,
    pub target_rows_checked: usize,
    pub source_checksum: String,
    pub target_checksum: String,
    pub checksum_match: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MigrationReport {
    pub dry_run: bool,
    pub applied_migrations: bool,
    pub tables: Vec<TableMigrationReport>,
    pub warnings: Vec<String>,
    pub all_checksums_match: bool,
}

impl MigrationReport {
    pub fn new(dry_run: bool, applied_migrations: bool) -> Self {
        Self {
            dry_run,
            applied_migrations,
            tables: Vec::new(),
            warnings: Vec::new(),
            all_checksums_match: true,
        }
    }

    pub fn push_table(&mut self, entry: TableMigrationReport) {
        if !entry.checksum_match {
            self.all_checksums_match = false;
        }
        self.tables.push(entry);
    }

    pub fn warn(&mut self, msg: impl Into<String>) {
        self.warnings.push(msg.into());
    }

    pub fn print_summary(&self) {
        println!(
            "=== BVDKKH Workspace Migration Report (dry_run={}, applied_migrations={}) ===",
            self.dry_run, self.applied_migrations
        );
        println!(
            "{:<10} {:<28} {:>6} {:>7} {:>7} {:<8} SHA256(12)",
            "SOURCE", "TABLE", "SRC", "SKIPPED", "CHECKED", "MATCH"
        );
        for t in &self.tables {
            let short = &t.source_checksum[..t.source_checksum.len().min(12)];
            println!(
                "{:<10} {:<28} {:>6} {:>7} {:>7} {:<8} {}",
                t.source,
                t.table,
                t.source_rows,
                t.skipped_rows,
                t.target_rows_checked,
                if t.checksum_match { "OK" } else { "FAIL" },
                short
            );
        }
        if !self.warnings.is_empty() {
            println!("--- Warnings ({}) ---", self.warnings.len());
            for w in &self.warnings {
                println!("  ! {w}");
            }
        }
        println!(
            "Result: {}",
            if self.all_checksums_match {
                "ALL CHECKSUMS MATCH"
            } else {
                "CHECKSUM MISMATCH"
            }
        );
    }
}
