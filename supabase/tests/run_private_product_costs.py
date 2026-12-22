#!/usr/bin/env python3
"""Local PostgreSQL only: pre-SYP baseline, private-cost migration, focused regressions.

Run: python3 supabase/tests/run_private_product_costs.py
Uses sudo -u postgres and isolated throwaway databases, never Supabase/network.
This deliberately tests the historical USD-compatible baseline only; final SYP
fresh/upgrade coverage lives in run_syp_only.py. --skip-concurrency skips races.
Logs are in tests/private_cost_results/.
"""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import sys

import run_tests as old

ROOT = Path(__file__).resolve().parents[1]
MIGRATION = ROOT / 'migrations' / '202612180001_private_product_costs.sql'
RESULTS = ROOT / 'tests' / 'private_cost_results'


def financial_fingerprint(db: str) -> str:
    """Entire financial rows, not just totals, must survive this migration."""
    return old.scalar(db, """
        select md5(jsonb_build_object(
          'products',(select coalesce(jsonb_agg(to_jsonb(p) order by p.id),'[]') from public.products p),
          'orders',(select coalesce(jsonb_agg(to_jsonb(o) order by o.id),'[]') from public.orders o),
          'items',(select coalesce(jsonb_agg(to_jsonb(i) order by i.id),'[]') from public.order_items i),
          'rates',(select coalesce(jsonb_agg(to_jsonb(r) order by r.currency_code),'[]') from public.exchange_rates r)
        )::text)
    """)


def check_rerun(db: str) -> None:
    old.psql(db, """
      update public.categories set is_active=false,sort_order=91 where slug='general';
      insert into public.products(id,category_id,name_ar,name_en,price,sale_price,currency,stock_quantity)
      values ('85000000-0000-0000-0000-000000000001',(select id from public.categories where slug='men'),'Preserve USD','Preserve USD',27.50,22,'USD',4),
             ('85000000-0000-0000-0000-000000000002',(select id from public.categories where slug='men'),'Preserve SYP','Preserve SYP',90000,null,'SYP',3);
      insert into public.product_costs(product_id,cost_price) values('85000000-0000-0000-0000-000000000001',7);
      create policy cost_test_stale_public on public.product_costs for all to anon using(true) with check(true);
      grant select(cost_price),update(cost_price) on public.product_costs to anon;
      grant insert(product_id,cost_price) on public.product_costs to authenticated;
    """)
    fingerprint = financial_fingerprint(db)
    cost_fingerprint = old.scalar(db, "select md5(jsonb_agg(to_jsonb(c) order by c.product_id)::text) from public.product_costs c")
    old.file(db, MIGRATION)
    old.require(financial_fingerprint(db) == fingerprint,
                f'{db}: migration rerun never rewrites prices, stocks, orders, items or checkout currencies/rates')
    old.require(old.scalar(db, "select md5(jsonb_agg(to_jsonb(c) order by c.product_id)::text) from public.product_costs c") == cost_fingerprint,
                f'{db}: migration rerun preserves private cost values and timestamps')
    old.require(old.scalar(db, "select not is_active and sort_order=91 from public.categories where slug='general'") == 't',
                f'{db}: migration rerun never reactivates/reorders admin-hidden General')
    old.require(old.scalar(db, """select
      not has_any_column_privilege('anon','public.product_costs','SELECT,UPDATE') and
      not has_any_column_privilege('authenticated','public.product_costs','INSERT') and
      (select count(*)=1 from pg_policies where schemaname='public' and tablename='product_costs' and cmd='SELECT')
    """) == 't', f'{db}: rerun removes stale cost policies and column grants')
    old.psql(db, """
      delete from public.products where id in ('85000000-0000-0000-0000-000000000001','85000000-0000-0000-0000-000000000002');
      update public.categories set is_active=true,sort_order=4 where slug='general';
    """)


def cost_concurrency_tests(db: str) -> None:
    product_id = '86000000-0000-0000-0000-000000000001'

    def save(payload: dict) -> str:
        return "select public.admin_save_product('%s','%s'::jsonb,'[]','{}')" % (product_id, json.dumps(payload))

    initial = {'name_en': 'Concurrent costs', 'price': 10, 'cost_price': 2}
    old.psql(db, old.user_sql(save(initial), old.ADMIN))
    omitted = {'name_en': 'Concurrent costs', 'price': 10}
    updated = {**omitted, 'cost_price': 42}
    results = old.concurrent(db, [(save(updated if i == 5 else omitted), old.ADMIN) for i in range(12)])
    old.no_deadlock(results, 'private cost edit racing with 11 cost-omitting saves')
    old.require(all(result.returncode == 0 for result in results) and
                old.scalar(db, f"select cost_price from public.product_costs where product_id='{product_id}'") == '42.00',
                'concurrent cost-omitting saves cannot erase a committed explicit cost update')


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--keep', action='store_true', help='Keep isolated test databases for inspection')
    parser.add_argument('--skip-concurrency', action='store_true', help='Skip reused real-session concurrency suite')
    args = parser.parse_args()
    RESULTS.mkdir(exist_ok=True)
    old.RESULTS = RESULTS
    databases: list[str] = []
    try:
        old.require(MIGRATION.read_bytes() in (ROOT / 'schema.sql').read_bytes(),
                    'fresh-install schema includes the byte-identical private-cost migration')
        for kind in ('fresh', 'upgrade'):
            db = f'lvc_cost_test_{os.getpid()}_{kind}'
            databases.append(db)
            result = old.run(['sudo', '-u', 'postgres', 'createdb', db])
            if result.returncode:
                raise RuntimeError(result.stderr)
            old.file(db, ROOT / 'tests' / '00_mocks.sql')
            if kind == 'fresh':
                source = (ROOT / 'schema.sql').read_text()
                marker = '-- Private USD-reference purchase costs and minimal admin product entry.'
                if marker not in source:
                    raise RuntimeError('Could not locate historical pre-private-cost schema boundary')
                baseline = Path('/tmp') / f'lvc_pre_private_cost_{os.getpid()}.sql'
                baseline.write_text(source.split(marker, 1)[0])
                try:
                    old.file(db, baseline)
                finally:
                    baseline.unlink(missing_ok=True)
                old.report('PASS: historical fresh baseline stops before private-cost and final SYP migrations')
            else:
                old.file(db, ROOT / 'tests' / 'legacy_schema.sql')
                old.file(db, ROOT / 'tests' / '05_legacy_data.sql')
                # Preserve the old suite's pre-private-cost contract. Demo runs
                # before the new migration, matching the fresh schema ordering.
                for migration in sorted((ROOT / 'migrations').glob('*.sql')):
                    if migration.name >= MIGRATION.name:
                        break
                    old.file(db, migration)
                # Exercise renamed legacy slug constraints and keep unrelated
                # checks intact instead of depending on a hard-coded name.
                old.psql(db, """
                  alter table public.categories rename constraint categories_slug_check to cost_test_renamed_slug_check;
                  alter table public.categories add constraint cost_test_sort_order_check check(sort_order>=0);
                """)
            log = old.file(db, ROOT / 'tests' / '10_integration.sql')
            old.report(f'PASS: {kind}: {log.count("PASS")} existing integration assertions/error expectations')
            before = financial_fingerprint(db)
            old.file(db, MIGRATION)
            old.require(financial_fingerprint(db) == before,
                        f'{kind}: private-cost migration preserves all existing financial rows')
            if kind == 'upgrade':
                old.require(old.scalar(db, "select count(*)=2 from pg_constraint where conrelid='public.categories'::regclass and conname in ('cost_test_renamed_slug_check','cost_test_sort_order_check')") == 't',
                            'renamed slug CHECK is extended without dropping unrelated category checks')
            check_rerun(db)
            log = old.file(db, ROOT / 'tests' / '20_private_product_costs.sql')
            old.report(f'PASS: {kind}: {log.count("PASS")} private-cost/sparse-save assertions/error expectations')
            if kind == 'fresh' and not args.skip_concurrency:
                old.concurrency_tests(db)
                cost_concurrency_tests(db)
        old.report('ALL PRIVATE-COST POSTGRESQL TESTS PASSED. No live Supabase changes or network calls.')
        return 0
    except Exception as exc:
        old.report(f'FAILED: {exc}')
        return 1
    finally:
        if args.keep:
            old.report('Databases retained: ' + ', '.join(databases))
        else:
            for db in databases:
                old.run(['sudo', '-u', 'postgres', 'dropdb', '--if-exists', db])
            old.report('Isolated private-cost test databases removed.')
        (RESULTS / 'summary.txt').write_text('\n'.join(old.SUMMARY) + '\n')


if __name__ == '__main__':
    sys.exit(main())
