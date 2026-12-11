#!/usr/bin/env python3
"""
Reparent all contracts of one platform from account A to account B (Subscription25 / Salesforce).

  python3 reparent_platform.py --from 0011t00000G837qAAB --to 001bR00000mP8LOQA0 --platform 5 \
        --termination-date 2026-11-30            # dry run: only reads, writes plan + backups, changes nothing
  ... add --execute                                # really do it (prod default, -o to change org)
  ... add --yes-account-checked                    # skip the interactive "to account" confirmation

Why clone: an activated contract's account cannot be changed (ENTITY_IS_LOCKED), and Contract Product's
Contract field is read-only. So every contract is cloned onto the new account and the old one is terminated.

Steps (each one is idempotent-ish: contracts without extId__c on the source are treated as already migrated):
  1 backup        contracts / contract products / assets of the source account (JSON in ./run_<ts>/)
  2 assets        hardware assets of the contracts -> new account (AccountId, Account_Hardware__c / Account_Entity__c)
  3 contracts     clone as Draft on the new account, extId__c moved (old cleared first, field is unique)
  4 products      clone contract products (old extId__c cleared with the ERU bypass; terminated ones inserted with ERU)
  5 first invoice Subscription25__First_Invoice_Date__c = min(end date of the last positive order, termination date) + 1
                  (falls back to termination date + 1 when the old contract has no orders)
  6 terminate old Activated old contracts: Sub25 credit correction from termination date + 1, product stamped, then the
                  contract (Termination_Method__c = Full Credit). Creates the Draft credit orders. One transaction each
                  (a batch hits the SOQL limit). Already-terminated old contracts are left alone.
  7 account check target account configuration side by side with the source account, asks for confirmation
  8 activate      new contracts -> Activated. Clones of already-terminated contracts get Termination_Method__c =
                  No Credit first and come up as Terminated without orders. Orders stay Draft (invoicing picks them up).

Needs: sf CLI logged in to the org, Util_System.setEruIluvatar(Boolean) in the org (ERU bypass, restored after use).
"""
import argparse, json, os, subprocess, sys, tempfile, time
from datetime import date, timedelta

ACCOUNT_CHECK_FIELDS = [
    'Name', 'BillingCountry', 'CurrencyIsoCode', 'Deactivated__c', 'Block_Syncing_Exact__c',
    'InvoiceTerm__c', 'Invoice_Period__c', 'OrderOffsetTerm__c', 'ContractTerm__c', 'RenewalTerm__c', 'NoticeTerm__c',
    'Create_Invoices_in_Advance_on__c', 'Subscription25__Invoice_Date_Based_On__c', 'Subscription25__Payment_Method__c',
    'Subscription25__Payment_Term__c', 'Invoice_Grouping__c', 'Invoice_Grouping_Option__c',
    'Subscription25__Consolidated_Invoices__c', 'Invoice_VAT_Calculation__c', 'Subscription25__VAT_Exempt__c',
    'FinancialDebtorNumber__c',
]
# Contract / contract product fields that are never copied
CONTRACT_SKIP = {'AccountId', 'Status', 'StatusCode', 'extId__c', 'External_ID__c', 'ActivatedDate', 'ActivatedById',
                 'Termination_Method__c'}
CP_SKIP = {'Subscription25__Contract__c', 'extId__c', 'External_ID__c', 'FinancialIdProduct__c', 'Subscription25__Recurring_Order__c',
           'Parent__c', 'Subscription25__Mock_Decimal__c', 'DoActivate__c', 'CreatedDate', 'CreatedById',
           'LastModifiedDate', 'LastModifiedById'}

args = None
RUN = None


def sf(*a, ok_fail=False):
    r = subprocess.run(['sf', *a, '-o', args.org], capture_output=True, text=True)
    if r.returncode and not ok_fail:
        raise RuntimeError((r.stdout + r.stderr)[-600:])
    return r


def query(soql):
    d = json.loads(sf('data', 'query', '-q', soql, '--json').stdout)
    return d['result']['records']


def rest(method, path, body=None):
    cmd = ['api', 'request', 'rest', f'/services/data/v64.0/{path}', '--method', method]
    tmp = None
    if body is not None:
        tmp = tempfile.NamedTemporaryFile('w', suffix='.json', delete=False)
        json.dump(body, tmp); tmp.close()
        cmd += ['--body', f'@{tmp.name}']
    r = sf(*cmd, ok_fail=True)
    if tmp: os.unlink(tmp.name)
    out = r.stdout.strip()
    return r.returncode == 0, (json.loads(out) if out.startswith(('{', '[')) else out or r.stderr[-400:])


def create(obj, body):
    ok, res = rest('POST', f'sobjects/{obj}', body)
    if not ok or not (isinstance(res, dict) and res.get('success')):
        raise RuntimeError(f'create {obj} failed: {res}')
    return res['id']


def update(obj, rid, body):
    ok, res = rest('PATCH', f'sobjects/{obj}/{rid}', body)
    if not ok:
        raise RuntimeError(f'update {obj} {rid} failed: {res}')


def apex(code):
    path = os.path.join(RUN, f'tmp_{int(time.time()*1000)}.apex')
    open(path, 'w').write(code)
    r = sf('apex', 'run', '-f', path, ok_fail=True)
    return r.returncode == 0 and 'Compiled successfully' in r.stdout, r.stdout + r.stderr


def act(msg, fn):
    """dry run prints the action, execute runs it"""
    if not args.execute:
        print('  [dry-run]', msg); return None
    print('  [do]     ', msg)
    return fn()


def creatable_fields(obj):
    d = json.loads(sf('sobject', 'describe', '-s', obj, '--json').stdout)['result']['fields']
    return [f['name'] for f in d if f['createable'] and not f['calculated']]


def ids(l): return ','.join(f"'{i}'" for i in l)


def main():
    global args, RUN
    p = argparse.ArgumentParser()
    p.add_argument('--from', dest='src', required=True)
    p.add_argument('--to', dest='dst', required=True)
    p.add_argument('--platform', required=True, help='Contract.System_Platform__c value, e.g. 5')
    p.add_argument('--termination-date', required=True, help='old contracts end on this date (YYYY-MM-DD), e.g. 2026-11-30')
    p.add_argument('--org', default='prod')
    p.add_argument('--execute', action='store_true')
    p.add_argument('--yes-account-checked', action='store_true')
    args = p.parse_args()
    term = date.fromisoformat(args.termination_date)
    RUN = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'run_' + time.strftime('%Y%m%d_%H%M%S'))
    os.makedirs(RUN)
    print(f"{'EXECUTE' if args.execute else 'DRY RUN'}  org={args.org}  {args.src} -> {args.dst}  platform={args.platform}  termination={term}")

    # ---------- discovery + backup
    accs = {a['Id']: a for a in query(f"SELECT Id,Name FROM Account WHERE Id IN ('{args.src}','{args.dst}')")}
    if len(accs) != 2: sys.exit('source or target account not found')
    print('  from:', accs[args.src]['Name'], '| to:', accs[args.dst]['Name'])
    cfn = creatable_fields('Contract')
    cpn = creatable_fields('Subscription25__Contract_Product__c')
    csel = ','.join(sorted(set(cfn) | {'Id', 'ContractNumber', 'Status'}))
    contracts = query(f"SELECT {csel} FROM Contract WHERE AccountId='{args.src}' AND System_Platform__c='{args.platform}'")
    todo = [c for c in contracts if c['extId__c']]
    print(f'  contracts on platform {args.platform}: {len(contracts)}, to migrate (extId__c set): {len(todo)}')
    if not todo: sys.exit('nothing to migrate')
    cids = [c['Id'] for c in todo]
    cpsel = ','.join(sorted(set(cpn) | {'Id', 'Name', 'Subscription25__Contract__c'}))
    cps = query(f"SELECT {cpsel} FROM Subscription25__Contract_Product__c WHERE Subscription25__Contract__c IN ({ids(cids)})")
    aset = {c[k] for c in todo for k in ('Hardware__c', 'Asset__c', 'Entity__c') if c.get(k)}
    assets = query(f"SELECT Id,Name,AccountId,Account_Hardware__c,Account_Entity__c FROM Asset WHERE Id IN ({ids(aset)})") if aset else []
    for n, o in (('contracts', todo), ('contract_products', cps), ('assets', assets)):
        json.dump(o, open(os.path.join(RUN, f'backup_{n}.json'), 'w'), indent=1, default=str)
    print(f'  backup written to {RUN}: {len(todo)} contracts, {len(cps)} products, {len(assets)} assets')

    # last positive order end per contract -> first invoice date
    first_inv = {}
    for c in todo:
        o = query(f"SELECT EndDate FROM Order WHERE Contract__c='{c['Id']}' AND TotalAmount>0 AND EndDate!=null ORDER BY EndDate DESC LIMIT 1")
        last_end = date.fromisoformat(o[0]['EndDate']) if o else term
        first_inv[c['Id']] = min(last_end, term) + timedelta(days=1)

    # ---------- 2 assets
    print('2 assets')
    for a in assets:
        body = {}
        if a['AccountId'] == args.src: body['AccountId'] = args.dst
        if a['Account_Hardware__c'] == args.src: body['Account_Hardware__c'] = args.dst
        if a['Account_Entity__c'] == args.src: body['Account_Entity__c'] = args.dst
        if body: act(f"asset {a['Name']} {body}", lambda a=a, body=body: update('Asset', a['Id'], body))

    # ---------- 3 contracts
    print('3 contracts (clone as Draft)')
    new = {}  # old id -> new id
    for c in todo:
        def clone(c=c):
            update('Contract', c['Id'], {'extId__c': None})
            body = {k: v for k, v in c.items() if k in cfn and k not in CONTRACT_SKIP and v is not None and 'Accuracy' not in k}
            body.update(AccountId=args.dst, Status='Draft', extId__c=c['extId__c'])
            try:
                new[c['Id']] = create('Contract', body)
            except Exception:
                update('Contract', c['Id'], {'extId__c': c['extId__c']}); raise
            print('           ->', c['ContractNumber'], new[c['Id']])
        act(f"{c['ContractNumber']} ({c['Status']}) extId {c['extId__c']}", clone)

    # ---------- 4 contract products
    print('4 contract products')
    by_contract = {}
    for cp in cps: by_contract.setdefault(cp['Subscription25__Contract__c'], []).append(cp)
    for c in todo:
        for cp in by_contract.get(c['Id'], []):
            def clone_cp(c=c, cp=cp):
                lines = ['Boolean prior = Util_System.getEruIluvatar();', 'Util_System.setEruIluvatar(true);', 'try {',
                         f"  update new Subscription25__Contract_Product__c(Id='{cp['Id']}', extId__c=null);",
                         f"  Subscription25__Contract_Product__c p = new Subscription25__Contract_Product__c(Subscription25__Contract__c='{new[c['Id']]}', extId__c='{cp['extId__c']}');"]
                for k, v in cp.items():
                    if k not in cpn or k in CP_SKIP or v is None or k in ('Id', 'Name', 'extId__c'): continue
                    if isinstance(v, bool): val = str(v).lower()
                    elif isinstance(v, (int, float)): val = str(v)
                    elif k.endswith('_Date__c') or k in ('Service_End_Date__c',): val = f"Date.valueOf('{v}')"
                    else: val = "'" + str(v).replace('\\', '\\\\').replace("'", "\\'") + "'"
                    lines.append(f'  p.{k} = {val};')
                lines += ["  Database.SaveResult r = Database.insert(p, false);",
                          "  System.debug('INS ok=' + r.isSuccess() + ' ' + r.getId() + ' ' + r.getErrors());",
                          '} finally { Util_System.setEruIluvatar(prior); }']
                ok, out = apex('\n'.join(lines))
                if not ok or 'INS ok=true' not in out: raise RuntimeError('contract product clone failed: ' + out[-500:])
                print('           ->', cp['Name'], 'cloned')
            act(f"{c['ContractNumber']} {cp['Name']} ({cp['Subscription25__Status__c']})", clone_cp)

    # ---------- 5 first invoice date
    print('5 first invoice date = min(last positive order end, termination date) + 1')
    for c in todo:
        if c['Status'] == 'Terminated':
            print(f"  skip {c['ContractNumber']} (already terminated, no orders wanted)"); continue
        act(f"{c['ContractNumber']} -> {first_inv[c['Id']]}",
            lambda c=c: update('Contract', new[c['Id']], {'Subscription25__First_Invoice_Date__c': str(first_inv[c['Id']]),
                                                          'Subscription25__Next_Date__c': str(first_inv[c['Id']])}))

    # ---------- 6 terminate old (activated ones)
    print(f'6 terminate old contracts, Full Credit, {term}')
    for c in todo:
        if c['Status'] == 'Terminated':
            print(f"  skip {c['ContractNumber']} (already terminated)"); continue
        def term_old(c=c):
            cpids = [cp['Id'] for cp in by_contract.get(c['Id'], []) if cp['Subscription25__Status__c'] in ('Ready', 'Activated', 'Closed')]
            d = f'Date.newInstance({term.year},{term.month},{term.day})'
            code = f"""Date td = {d};
Subscription25.Neko_Contract_0.ContractProductCorrectorInput i = new Subscription25.Neko_Contract_0.ContractProductCorrectorInput();
i.contractProductIds = new Set<Id>{{{ids(cpids)}}}; i.createCorrectionsFrom = td.addDays(1); i.saveCorrections = true;
Subscription25.Neko_Contract_0.ContractProductCorrector c = new Subscription25.Neko_Contract_0.ContractProductCorrector(i);
c.runCorrection(); c.saveCorrection();
List<Subscription25__Contract_Product__c> u = new List<Subscription25__Contract_Product__c>();
for (Id x : new List<Id>{{{ids(cpids)}}}) u.add(new Subscription25__Contract_Product__c(Id=x, Service_End_Date__c=td, Subscription25__Termination_Date__c=td, Subscription25__Exclude_From_Corrections__c=true));
update u;
update new Contract(Id='{c['Id']}', Termination_Method__c='Full Credit', Subscription25__Termination_Date__c=td, Service_End_Date__c=td);
System.debug('TERM_OK');"""
            ok, out = apex(code)
            if 'TERM_OK' not in out: raise RuntimeError('terminate failed: ' + out[-500:])
        act(f"{c['ContractNumber']}", term_old)

    # ---------- 7 account check
    print('7 account check (target vs source)')
    sel = ','.join(ACCOUNT_CHECK_FIELDS)
    a_src = query(f"SELECT {sel} FROM Account WHERE Id='{args.src}'")[0]
    a_dst = query(f"SELECT {sel} FROM Account WHERE Id='{args.dst}'")[0]
    print(f"  {'field':44}{'from':28}to")
    diffs = 0
    for f in ACCOUNT_CHECK_FIELDS:
        s, t = a_src.get(f), a_dst.get(f)
        flag = '' if s == t else '  <-- differs'
        diffs += s != t and f != 'Name'
        print(f'  {f:44}{str(s):28}{t}{flag}')
    if a_dst.get('Deactivated__c') or a_dst.get('Block_Syncing_Exact__c'):
        print('  !! target account is deactivated or has syncing blocked');
    if not args.execute:
        print('  [dry-run] would ask for confirmation here, then activate');
    elif not args.yes_account_checked:
        if input(f'  {diffs} setting(s) differ. Target account OK? type yes to activate: ').strip().lower() != 'yes':
            sys.exit('stopped before activation (new contracts stay Draft)')

    # ---------- 8 activate
    print('8 activate new contracts')
    for c in todo:
        def activate(c=c):
            nid = new[c['Id']]
            if c['Status'] == 'Terminated':
                update('Contract', nid, {'Termination_Method__c': 'No Credit'})
            update('Contract', nid, {'Status': 'Activated'})
            if c['Status'] == 'Terminated':  # cloned terminated contract may already have flipped to Terminated: set method after
                update('Contract', nid, {'Termination_Method__c': 'No Credit'})
        act(f"{c['ContractNumber']}" + (' (as Terminated, No Credit, no orders)' if c['Status'] == 'Terminated' else ''), activate)

    print('done. Orders (December / credit) stay Draft: invoicing picks them up.' if args.execute else 'dry run finished, nothing changed.')


if __name__ == '__main__':
    main()
