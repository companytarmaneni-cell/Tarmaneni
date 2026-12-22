#!/usr/bin/env python3
"""Local PostgreSQL only. Isolated databases, auth/storage mocks, no network credentials."""
from __future__ import annotations
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import subprocess
import sys
import uuid

ROOT = Path(__file__).resolve().parents[1]
RESULTS = ROOT / 'tests' / 'results'
ADMIN = '10000000-0000-0000-0000-000000000011'
USER = '10000000-0000-0000-0000-000000000012'
OTHER = '10000000-0000-0000-0000-000000000013'
MIGRATION = ROOT / 'migrations' / '202611290001_harden_shop.sql'
ANALYTICS_MIGRATION = ROOT / 'migrations' / '202612010001_market_analytics.sql'
CURRENCY_MIGRATION = ROOT / 'migrations' / '202612020001_usd_syp_daily_rate.sql'
COLLECTIONS_MIGRATION = ROOT / 'migrations' / '202612040001_store_collections.sql'
STORE_CONTACT_MIGRATION = ROOT / 'migrations' / '202612040002_store_contact_details.sql'
ABOUT_PAGE_MIGRATION = ROOT / 'migrations' / '202612050001_about_page_management.sql'
SUMMARY: list[str] = []
DBS: list[str] = []


def report(text: str) -> None:
    SUMMARY.append(text)
    print(text, flush=True)


def run(command: list[str], *, sql: str | None = None, timeout: int = 90) -> subprocess.CompletedProcess[str]:
    return subprocess.run(command, input=sql, text=True, capture_output=True, timeout=timeout)


def psql(db: str, sql: str, *, allow_error: bool = False) -> subprocess.CompletedProcess[str]:
    result = run(['sudo', '-u', 'postgres', 'psql', '-X', '-qAt', '-v', 'ON_ERROR_STOP=1', '-d', db], sql=sql)
    if result.returncode and not allow_error:
        raise RuntimeError(result.stderr + '\n' + result.stdout)
    return result


def file(db: str, path: Path) -> str:
    # Feed SQL through stdin: the postgres OS user cannot traverse a typical
    # /home/ubuntu directory even when the individual files are world-readable.
    result = run(['sudo', '-u', 'postgres', 'psql', '-X', '-v', 'ON_ERROR_STOP=1', '-d', db],
                 sql=path.read_text())
    log = result.stdout + '\n' + result.stderr
    (RESULTS / f'{db}_{path.name}.log').write_text(log)
    if result.returncode:
        raise RuntimeError(f'{path}:\n{result.stderr}')
    return log


def scalar(db: str, sql: str) -> str:
    return psql(db, sql).stdout.strip().splitlines()[-1]


def require(ok: bool, text: str) -> None:
    if not ok:
        raise AssertionError(text)
    report('PASS: ' + text)


def user_sql(query: str, uid: str = USER) -> str:
    return f"begin; set local lock_timeout='10s'; set local statement_timeout='20s'; set local role authenticated; select set_config('request.jwt.claim.sub','{uid}',true); {query}; commit;"


def product_id(n: int) -> str:
    return f'70000000-0000-0000-0000-{n:012d}'


def variant_id(n: int) -> str:
    return f'71000000-0000-0000-0000-{n:012d}'


def save(db: str, n: int, stock: int, variants: list[dict] | None = None) -> str:
    payload = {'category_id': scalar(db, "select id from public.categories where slug='men'"),
               'name_ar': f'Product {n}', 'name_en': f'Product {n}', 'price': 10,
               'currency': 'USD', 'stock_quantity': stock, 'is_active': True}
    return "select public.admin_save_product('%s','%s'::jsonb,'%s'::jsonb,'{}'::text[])" % (
        product_id(n), json.dumps(payload), json.dumps(variants or []))


def order(request_id: str, items: list[dict]) -> str:
    return "select public.place_order('%s','%s'::jsonb,'Customer','123456','Local test address')->>'id'" % (request_id, json.dumps(items))


def lines(n: int, qty: int, variant: int | None = None) -> list[dict]:
    line = {'product_id': product_id(n), 'quantity': qty}
    if variant is not None:
        line['variant_id'] = variant_id(variant)
    return [line]


def concurrent(db: str, queries: list[tuple[str, str]]) -> list[subprocess.CompletedProcess[str]]:
    def worker(entry: tuple[str, str]) -> subprocess.CompletedProcess[str]:
        query, uid = entry
        return psql(db, user_sql(query, uid), allow_error=True)
    with ThreadPoolExecutor(max_workers=12) as executor:
        return list(executor.map(worker, queries))


def no_deadlock(results: list[subprocess.CompletedProcess[str]], label: str) -> None:
    require(all('deadlock detected' not in x.stderr and 'lock timeout' not in x.stderr and
                'statement timeout' not in x.stderr for x in results), label + ': no deadlock/timeouts')


def concurrency_tests(db: str) -> None:
    psql(db, f"insert into auth.users(id,email_confirmed_at) values ('{ADMIN}',now()),('{USER}',now()),('{OTHER}',now()); update public.profiles set role='admin' where id='{ADMIN}';")
    psql(db, user_sql(save(db, 1, 50), ADMIN))
    request = str(uuid.uuid4())
    results = concurrent(db, [(order(request, lines(1, 3)), USER)] * 12)
    no_deadlock(results, '12 simultaneous identical requests')
    require(all(x.returncode == 0 for x in results), 'all identical retries succeed')
    ids = {x.stdout.strip().splitlines()[-1] for x in results}
    require(len(ids) == 1, 'identical retries return the same order UUID')
    require(scalar(db, f"select count(*) from public.orders where user_id='{USER}' and request_id='{request}'") == '1' and
            scalar(db, f"select stock_quantity from public.products where id='{product_id(1)}'") == '47',
            'one order and one deduction under concurrent idempotency')

    psql(db, user_sql(save(db, 2, 40), ADMIN))
    request = str(uuid.uuid4())
    results = concurrent(db, [(order(request, lines(2, 1)), USER), (order(request, lines(2, 2)), USER)])
    no_deadlock(results, 'same request ID / differing payload')
    require(sum(x.returncode == 0 for x in results) == 1 and
            sum('request_conflict' in x.stderr for x in results) == 1,
            'one conflicting payload succeeds and the other fails request_conflict')
    require(scalar(db, f"select stock_quantity from public.products where id='{product_id(2)}'") in {'38', '39'}, 'conflict deducts only winning quantity')

    psql(db, user_sql(save(db, 3, 20), ADMIN))
    results = concurrent(db, [(order(str(uuid.uuid4()), lines(3, 3)), USER) for _ in range(12)])
    no_deadlock(results, 'oversell contention')
    require(sum(x.returncode == 0 for x in results) == 6 and
            sum('insufficient_stock' in x.stderr for x in results) == 6 and
            scalar(db, f"select stock_quantity from public.products where id='{product_id(3)}'") == '2',
            'concurrent orders cannot oversell: six sales, stock two')

    psql(db, user_sql(save(db, 4, 100) + ';' + save(db, 5, 100), ADMIN))
    queries = []
    for i in range(12):
        items = lines(4, 1) + lines(5, 1)
        if i % 2:
            items.reverse()
        queries.append((order(str(uuid.uuid4()), items), USER))
    results = concurrent(db, queries)
    no_deadlock(results, 'reversed multi-product line order')
    require(all(x.returncode == 0 for x in results) and
            scalar(db, f"select min(stock_quantity) from public.products where id in ('{product_id(4)}','{product_id(5)}')") == '88',
            'deterministic row locks handle reversed payload order')

    variants = [{'id': variant_id(6), 'size': 'M', 'color': 'Black', 'stock_quantity': 10, 'is_active': True}]
    psql(db, user_sql(save(db, 6, 0, variants), ADMIN))
    request = str(uuid.uuid4())
    oid = psql(db, user_sql(order(request, lines(6, 4, 6)))).stdout.strip().splitlines()[-1]
    results = concurrent(db, [(f"select public.cancel_order('{oid}')", USER),
                              (f"select public.admin_transition_order('{oid}','cancelled')", ADMIN)])
    no_deadlock(results, 'customer/admin simultaneous cancellation')
    require(sum(x.returncode == 0 for x in results) == 1 and sum('invalid_transition' in x.stderr for x in results) == 1,
            'exactly one concurrent cancellation wins')
    require(scalar(db, f"select stock_quantity from public.product_variants where id='{variant_id(6)}'") == '10' and
            scalar(db, f"select status||':'||stock_released::text from public.orders where id='{oid}'") == 'cancelled:true',
            'concurrent cancellation restores original variant once')

    psql(db, user_sql(save(db, 7, 0, [{'id': variant_id(7), 'stock_quantity': 10, 'is_active': True}]), ADMIN))
    oid = psql(db, user_sql(order(str(uuid.uuid4()), lines(7, 4, 7)))).stdout.strip().splitlines()[-1]
    results = concurrent(db, [(save(db, 7, 0, []), ADMIN), (f"select public.cancel_order('{oid}')", USER)])
    no_deadlock(results, 'archive/save concurrent with cancellation')
    require(all(x.returncode == 0 for x in results) and
            scalar(db, f"select stock_quantity||':'||is_active::text from public.product_variants where id='{variant_id(7)}'") == '10:false',
            'archive/cancel race preserves refs and stock')

    psql(db, user_sql(save(db, 8, 10), ADMIN))
    results = concurrent(db, [(order(str(uuid.uuid4()), lines(8, 1)), USER),
                              (f"select public.admin_delete_product('{product_id(8)}')", ADMIN)])
    no_deadlock(results, 'delete concurrent with checkout')
    require(sum(x.returncode == 0 for x in results) == 1 and
            any('product_unavailable' in x.stderr or 'product_has_unsettled_orders' in x.stderr for x in results),
            'delete/checkout race either deletes first or retains unsettled product')
    require(scalar(db, f"select count(*) from public.order_items where product_id='{product_id(8)}'") ==
            scalar(db, f"select count(*) from public.products where id='{product_id(8)}'"),
            'delete/checkout cannot commit an order with a lost stock reference')

    psql(db, user_sql(save(db, 9, 0), ADMIN))
    psql(db, user_sql(save(db, 10, 0), ADMIN))
    same_variant = [{'id': variant_id(999), 'stock_quantity': 5, 'is_active': True}]
    results = concurrent(db, [(save(db, 9, 0, same_variant), ADMIN), (save(db, 10, 0, same_variant), ADMIN)])
    no_deadlock(results, 'new variant UUID collision across products')
    require(sum(x.returncode == 0 for x in results) == 1 and sum('variant_unavailable' in x.stderr for x in results) == 1,
            'foreign variant UUID collision cannot overwrite another product')

    # Definitive price/total boundary test: two items exceed numeric(12,2), rollback.
    payload = {'category_id': scalar(db, "select id from public.categories where slug='men'"),
               'name_ar': 'Max', 'name_en': 'Max', 'price': 9999999999.99, 'currency': 'USD',
               'stock_quantity': 2, 'is_active': True}
    query = "select public.admin_save_product('%s','%s'::jsonb,'[]','{}')" % (product_id(11), json.dumps(payload))
    psql(db, user_sql(query, ADMIN))
    result = psql(db, user_sql(order(str(uuid.uuid4()), lines(11, 2))), allow_error=True)
    require(result.returncode != 0 and 'order_total_out_of_range' in result.stderr and
            scalar(db, f"select stock_quantity from public.products where id='{product_id(11)}'") == '2',
            'numeric total overflow rejects atomically')
    report('Concurrent real-session suite finished.')


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--keep', action='store_true', help='Keep isolated local test databases for inspection')
    args = parser.parse_args()
    RESULTS.mkdir(exist_ok=True)
    try:
        from pglast import parse_sql
        for path in [ROOT / 'schema.sql', MIGRATION, ANALYTICS_MIGRATION,
                     CURRENCY_MIGRATION, COLLECTIONS_MIGRATION, STORE_CONTACT_MIGRATION,
                     ABOUT_PAGE_MIGRATION]:
            report(f'Grammar: {path.name}: {len(parse_sql(path.read_text()))} statements parsed')
    except ImportError:
        report('Grammar check skipped: optional pglast unavailable; PostgreSQL still parses/executes all SQL.')
    try:
        for kind in ['fresh', 'upgrade']:
            db = f'lvc_shop_test_{os.getpid()}_{kind}'
            DBS.append(db)
            result = run(['sudo', '-u', 'postgres', 'createdb', db])
            if result.returncode:
                raise RuntimeError(result.stderr)
            file(db, ROOT / 'tests' / '00_mocks.sql')
            if kind == 'fresh':
                file(db, ROOT / 'schema.sql')
                file(db, ROOT / 'schema.sql')
                file(db, ABOUT_PAGE_MIGRATION)
                file(db, ABOUT_PAGE_MIGRATION)
                report('PASS: about page management migration applies and reruns safely')
                report('PASS: standalone schema and daily currency controls execute and rerun safely')
            else:
                file(db, ROOT / 'tests' / 'legacy_schema.sql')
                file(db, ROOT / 'tests' / '05_legacy_data.sql')
                file(db, MIGRATION)
                fingerprint = scalar(db, "select md5(row_to_json(t)::text) from (select p.id,p.name_en,p.stock_quantity,u.full_name,o.subtotal,o.total,i.quantity from public.products p join public.order_items i on i.product_id=p.id join public.orders o on o.id=i.order_id join public.profiles u on u.id=o.user_id where p.id='90000000-0000-0000-0000-000000000001') t")
                file(db, MIGRATION)
                file(db, ANALYTICS_MIGRATION)
                file(db, ANALYTICS_MIGRATION)
                report('PASS: market analytics migration applies and reruns safely')
                file(db, CURRENCY_MIGRATION)
                file(db, CURRENCY_MIGRATION)
                require(scalar(db, "select not is_active and currency='EUR' and price=9 from public.products where id='90000000-0000-0000-0000-000000000004'") == 't', 'legacy EUR product is archived without price conversion')
                require(fingerprint == scalar(db, "select md5(row_to_json(t)::text) from (select p.id,p.name_en,p.stock_quantity,u.full_name,o.subtotal,o.total,i.quantity from public.products p join public.order_items i on i.product_id=p.id join public.orders o on o.id=i.order_id join public.profiles u on u.id=o.user_id where p.id='90000000-0000-0000-0000-000000000001') t"), 'currency migration rerun preserves historical user/product/order/items')
                report('PASS: USD/SYP migration applies and reruns safely')
                file(db, COLLECTIONS_MIGRATION)
                file(db, COLLECTIONS_MIGRATION)
                report('PASS: store collections migration applies and reruns safely')
                file(db, STORE_CONTACT_MIGRATION)
                file(db, STORE_CONTACT_MIGRATION)
                report('PASS: store contact details migration applies and reruns safely')
                file(db, ABOUT_PAGE_MIGRATION)
                file(db, ABOUT_PAGE_MIGRATION)
                report('PASS: about page management migration applies and reruns safely')
            log = file(db, ROOT / 'tests' / '10_integration.sql')
            report(f'PASS: {kind}: {log.count("PASS")} integration assertions/error expectations')
            if kind == 'fresh':
                concurrency_tests(db)
        report('ALL LOCAL POSTGRESQL TESTS PASSED. No live Supabase or Storage HTTP calls.')
        return 0
    except Exception as exc:
        report(f'FAILED: {exc}')
        return 1
    finally:
        if args.keep:
            report('Databases retained: ' + ', '.join(DBS))
        else:
            for db in DBS:
                run(['sudo', '-u', 'postgres', 'dropdb', '--if-exists', db])
            report('Isolated test databases removed.')
        (RESULTS / 'summary.txt').write_text('\n'.join(SUMMARY) + '\n')


if __name__ == '__main__':
    sys.exit(main())
