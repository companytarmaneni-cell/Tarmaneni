#!/usr/bin/env python3
"""Run sales-report SQL tests against disposable local PostgreSQL databases only.

Usage: python3 supabase/tests/run_admin_sales_reports.py
Never reads Supabase credentials or connects to a remote database.
"""
from __future__ import annotations

import os
from pathlib import Path
import sys

import run_tests as old

ROOT = Path(__file__).resolve().parents[1]
TESTS = ROOT / 'tests'
SCHEMA = ROOT / 'schema.sql'
COST_MIGRATION = ROOT / 'migrations' / '202612180001_private_product_costs.sql'
REPORT_MIGRATION = ROOT / 'migrations' / '202612180002_admin_sales_reports.sql'
LEGACY_FIXTURE = TESTS / '25_sales_report_legacy.sql'
REPORT_TEST = TESTS / '30_admin_sales_reports.sql'
RESULTS = TESTS / 'sales_report_results'
DBS: list[str] = []


def prepare_fixtures(db: str) -> None:
    # Deliberately bypass only the trigger in this disposable database to model
    # orders created before the delivery timestamp existed. The migration rerun
    # below must backfill them and mark those approximations as estimated.
    old.psql(db, 'drop trigger if exists lvc_record_order_delivery on public.orders;')
    old.file(db, LEGACY_FIXTURE)


def report_test(db: str, kind: str) -> None:
    log = old.file(db, REPORT_TEST)
    assertions = log.count('PASS:') + log.count('PASS expected error:')
    old.report(f'PASS: {kind}: {assertions} sales-report SQL assertions/error expectations')


def run_fresh(db: str) -> None:
    source = SCHEMA.read_text()
    marker = '-- SYP-only pricing and explicit one-time catalog reset.'
    if marker not in source:
        raise RuntimeError('Could not locate the pre-SYP sales-report schema boundary')
    baseline = source.split(marker, 1)[0]
    base_path = Path('/tmp') / f'lvc_sales_fresh_pre_syp_{os.getpid()}.sql'
    base_path.write_text(baseline)
    try:
        old.file(db, base_path)
    finally:
        base_path.unlink(missing_ok=True)
    old.report('PASS: fresh pre-SYP schema including the sales migration installs')
    prepare_fixtures(db)
    old.file(db, REPORT_MIGRATION)
    old.report('PASS: report migration reruns safely after legacy fixtures')
    report_test(db, 'fresh')


def run_upgrade(db: str) -> None:
    # Recreate the deployed 1.2.7 shape: the current standalone schema through
    # the private-cost migration, but not the new sales-report migration.
    source = SCHEMA.read_text()
    marker = '-- Private USD-reference purchase costs and minimal admin product entry.'
    if marker not in source:
        raise RuntimeError('Could not locate the v1.2.7 schema boundary')
    baseline = source.split(marker, 1)[0]
    base_path = Path('/tmp') / f'lvc_sales_127_baseline_{os.getpid()}.sql'
    base_path.write_text(baseline)
    try:
        old.file(db, base_path)
    finally:
        base_path.unlink(missing_ok=True)
    old.file(db, COST_MIGRATION)
    prepare_fixtures(db)
    old.file(db, REPORT_MIGRATION)
    old.file(db, REPORT_MIGRATION)
    old.report('PASS: v1.2.7 upgrade applies and reruns cost/report migrations')
    report_test(db, 'upgrade')


def main() -> int:
    RESULTS.mkdir(exist_ok=True)
    old.RESULTS = RESULTS
    old.SUMMARY.clear()
    try:
        old.require(REPORT_MIGRATION.read_bytes() in SCHEMA.read_bytes(),
                    'fresh schema embeds the byte-identical sales-report migration')
        for kind, prepare in (('fresh', run_fresh), ('upgrade', run_upgrade)):
            db = f'lvc_sales_test_{os.getpid()}_{kind}'
            DBS.append(db)
            result = old.run(['sudo', '-u', 'postgres', 'createdb', db])
            if result.returncode:
                raise RuntimeError(result.stderr)
            old.file(db, TESTS / '00_mocks.sql')
            prepare(db)
        old.report('ALL LOCAL SALES-REPORT POSTGRESQL TESTS PASSED. No live Supabase/network calls.')
        return 0
    except Exception as exc:
        old.report(f'FAILED: {exc}')
        return 1
    finally:
        for db in DBS:
            old.run(['sudo', '-u', 'postgres', 'dropdb', '--if-exists', db])
        old.report('Isolated sales-report test databases removed.')
        (RESULTS / 'summary.txt').write_text('\n'.join(old.SUMMARY) + '\n')


if __name__ == '__main__':
    sys.exit(main())
