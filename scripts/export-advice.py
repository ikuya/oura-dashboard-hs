"""Write a copy of the newest database backup that holds only the advice tables.

Usage: python3 -I scripts/export-advice.py BACKUP_DIR OUT_DIR

Everything else in the database can be fetched from Oura again, so only the
advice history and its follow-ups leave the machine. The newest
BACKUP_DIR/oura-YYYY-MM-DD.db (a consistent VACUUM INTO snapshot) is copied to
OUT_DIR/advice-YYYY-MM-DD.db with every other table dropped.
"""
import shutil
import sqlite3
import sys
import tempfile
from pathlib import Path

KEEP_TABLES = frozenset({"advice_history", "advice_followups"})


def newest_backup(backup_dir: Path) -> Path:
    """Return the newest oura-YYYY-MM-DD.db in backup_dir (names sort by date)."""
    backups = sorted(backup_dir.glob("oura-????-??-??.db"))
    if not backups:
        raise FileNotFoundError(f"no oura-YYYY-MM-DD.db in {backup_dir}")
    return backups[-1]


def export_advice(source: Path, target: Path) -> None:
    """Write source minus every table not in KEEP_TABLES to target."""
    partial = target.with_name(target.name + ".partial")
    with tempfile.TemporaryDirectory() as tmp:
        scratch = Path(tmp) / "scratch.db"
        shutil.copyfile(source, scratch)
        conn = sqlite3.connect(scratch)
        try:
            tables = [
                name
                for (name,) in conn.execute(
                    "SELECT name FROM sqlite_master"
                    " WHERE type = 'table' AND name NOT LIKE 'sqlite_%'"
                )
            ]
            for name in filter(lambda n: n not in KEEP_TABLES, tables):
                conn.execute(f'DROP TABLE "{name}"')
            missing = KEEP_TABLES - set(tables)
            if missing:
                raise RuntimeError(f"missing tables in {source}: {sorted(missing)}")
            conn.commit()
            # VACUUM INTO refuses an existing file; a leftover is a dead run.
            partial.unlink(missing_ok=True)
            conn.execute("VACUUM INTO ?", (str(partial),))
        finally:
            conn.close()
    # Renaming last means a crash never leaves a truncated advice-*.db behind.
    partial.replace(target)


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    backup_dir, out_dir = Path(argv[1]), Path(argv[2])
    source = newest_backup(backup_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    target = out_dir / source.name.replace("oura-", "advice-", 1)
    export_advice(source, target)
    print(f"advice export written: {target}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
