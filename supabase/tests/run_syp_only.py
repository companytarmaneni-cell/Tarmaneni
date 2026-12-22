#!/usr/bin/env python3
"""Local PostgreSQL only: final SYP schema and guarded upgrade tests.

Uses isolated disposable databases and auth/storage mocks; never reads or connects
with Supabase credentials. Run: python3 supabase/tests/run_syp_only.py
"""
from __future__ import annotations
import os
from pathlib import Path
import subprocess
import sys

import run_tests as local

ROOT = Path(__file__).resolve().parents[1]
TESTS = ROOT / 'tests'
MIGRATIONS = ROOT / 'migrations'
FINAL = MIGRATIONS / '202612200001_syp_only_pricing.sql'
DELIVERY_BY_PHONE = MIGRATIONS / '202612210001_delivery_by_phone.sql'
SCHEMA = ROOT / 'schema.sql'
RESULTS = TESTS / 'syp_only_results'
DBS: list[str] = []


def psql_file_allow_error(db: str, path: Path) -> subprocess.CompletedProcess[str]:
    return local.run(['sudo', '-u', 'postgres', 'psql', '-X', '-qAt', '-v', 'ON_ERROR_STOP=1', '-d', db],
                     sql=path.read_text())


def assert_upgrade_reset(db: str) -> None:
    local.require(local.scalar(db, "select to_regclass('public.exchange_rates') is null and count(*)=0 from public.products") == 't',
                  'upgrade drops FX table and clears the entire catalog')
    local.require(local.scalar(db, "select count(*)=1 and bool_and(path='90000000-0000-0000-0000-000000000001/photo.jpg') from public.storage_cleanup_queue") == 't',
                  'catalog wipe queues stored image paths before cascade deletion')
    local.require(local.scalar(db, """
      select count(*)=1 and bool_and(product_id is null and variant_id is null
        and product_name_en='Preserved legacy product' and product_name_ar='منتج قديم'
        and selected_color='Navy' and selected_size='L' and unit_price=12.50 and quantity=2
        and source_currency='EUR' and source_exchange_rate=0.92)
      from public.order_items where order_id='90000000-0000-0000-0000-000000000003'
    """) == 't', 'historical order-item snapshots survive unchanged and product FK becomes NULL')
    local.require(local.scalar(db, """
      select currency='USD' and exchange_rate=1 and subtotal=25 and delivery_fee=4.25 and total=29.25
        and status='delivered' and user_id='90000000-0000-0000-0000-000000000002'
      from public.orders where id='90000000-0000-0000-0000-000000000003'
    """) == 't', 'historical order identity, amounts, status and account remain unchanged')
    local.require(local.scalar(db, "select not exists(select 1 from information_schema.columns where table_schema='public' and table_name='store_settings' and column_name in ('delivery_fee_usd','delivery_fee_syp')) from public.store_settings where id=true") == 't',
                  'delivery fee settings are removed from the active store schema')
    local.require(local.scalar(db, "select count(*)=1 from public.profiles where id='90000000-0000-0000-0000-000000000002' and role='customer'") == 't',
                  'existing customer account remains intact')
    local.require(local.scalar(db, "select count(*)=0 from public.categories where slug in ('men','women','kids')") == 'f',
                  'categories are preserved')
    local.require(local.scalar(db, """
      select exists(select 1 from pg_constraint c
        join pg_attribute a on a.attrelid=c.conrelid and a.attnum=any(c.conkey)
        where c.conrelid='public.order_items'::regclass and c.contype='f'
          and c.confrelid='public.products'::regclass and a.attname='product_id' and c.confdeltype='n')
    """) == 't', 'order_items product FK uses ON DELETE SET NULL')


def main() -> int:
    RESULTS.mkdir(exist_ok=True)
    local.RESULTS = RESULTS
    local.SUMMARY.clear()
    try:
        local.require(FINAL.read_bytes() in SCHEMA.read_bytes() and DELIVERY_BY_PHONE.read_bytes() in SCHEMA.read_bytes(),
                      'fresh standalone schema embeds the byte-identical SYP and delivery-by-phone migrations')
        for kind in ('fresh', 'upgrade'):
            db = f'lvc_syp_test_{os.getpid()}_{kind}'
            DBS.append(db)
            created = local.run(['sudo', '-u', 'postgres', 'createdb', db])
            if created.returncode:
                raise RuntimeError(created.stderr)
            local.file(db, TESTS / '00_mocks.sql')
            if kind == 'fresh':
                local.file(db, SCHEMA)
                local.file(db, FINAL)
                local.file(db, DELIVERY_BY_PHONE)
                local.file(db, DELIVERY_BY_PHONE)
                local.report('PASS: fresh standalone schema installs and delivery-by-phone migration reruns safely')
            else:
                local.file(db, TESTS / 'legacy_schema.sql')
                local.file(db, TESTS / '05_legacy_data.sql')
                for migration in sorted(MIGRATIONS.glob('*.sql')):
                    if migration.name >= FINAL.name:
                        break
                    local.file(db, migration)
                # Preserve distinctive historical currency/rate and financial snapshots.
                local.psql(db, """
                  update public.orders set status='pending',subtotal=25,delivery_fee=4.25,total=29.25,currency='USD',exchange_rate=1
                    where id='90000000-0000-0000-0000-000000000003';
                  update public.order_items set selected_color='Navy',selected_size='L',source_currency='EUR',source_exchange_rate=0.92
                    where order_id='90000000-0000-0000-0000-000000000003';
                  update public.store_settings set delivery_fee_usd=15.50 where id=true;
                  insert into public.product_images(product_id,storage_path,sort_order)
                    values('90000000-0000-0000-0000-000000000001','90000000-0000-0000-0000-000000000001/photo.jpg',0);
                """)
                failed = psql_file_allow_error(db, FINAL)
                local.require(failed.returncode != 0 and 'syp_catalog_wipe_blocked' in failed.stderr,
                              'upgrade halts with a clear error when a non-settled order references a product')
                local.require(local.scalar(db, "select to_regclass('public.exchange_rates') is not null and exists(select 1 from public.products where id='90000000-0000-0000-0000-000000000001') and not exists(select 1 from public.storage_cleanup_queue where path='90000000-0000-0000-0000-000000000001/photo.jpg') and delivery_fee_usd=15.50 from public.store_settings where id=true") == 't',
                              'blocked upgrade rolls back all changes, including cleanup and pricing DDL')
                local.psql(db, "update public.orders set status='delivered' where id='90000000-0000-0000-0000-000000000003';")
                local.file(db, FINAL)
                local.file(db, DELIVERY_BY_PHONE)
                local.file(db, DELIVERY_BY_PHONE)
                local.report('PASS: legacy upgrade and delivery-by-phone migration succeed and rerun safely')
                assert_upgrade_reset(db)
            log = local.file(db, TESTS / '35_syp_only.sql')
            assertions = log.count('PASS:') + log.count('PASS expected error:')
            local.report(f'PASS: {kind}: {assertions} final-state SYP RPC/schema assertions')
        local.report('ALL SYP-ONLY TESTS PASSED using disposable local PostgreSQL only; no live Supabase/Storage calls.')
        return 0
    except Exception as exc:
        local.report(f'FAILED: {exc}')
        return 1
    finally:
        for db in DBS:
            local.run(['sudo', '-u', 'postgres', 'dropdb', '--if-exists', db])
        local.report('Isolated SYP test databases removed.')
        (RESULTS / 'summary.txt').write_text('\n'.join(local.SUMMARY) + '\n')


if __name__ == '__main__':
    sys.exit(main())
