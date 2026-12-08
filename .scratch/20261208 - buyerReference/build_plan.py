#!/usr/bin/env python3
"""Dry run for the buyer reference data swap. READ-ONLY against prod (sf data query), writes CSVs next to this script.
   usage: python3 -I build_plan.py [org]   (default org: prod)
Rules (same for accounts and for the invoice copies):
  1. cost center filled            -> Buyer Reference = cost center, Buyer Reference Remark = old payment remark (as is)
  2. remark starts with Referenzcode / Kostenstelle / KST / Referenz / Kostenträger <code> <rest>
                                   -> Buyer Reference = <code>, Buyer Reference Remark = <rest> (may be empty)
  3. anything else in the remark   -> Buyer Reference empty, Buyer Reference Remark = whole old remark, flagged PO? (Bestell..) or OTHER for review
Invoices: their own frozen old copy wins; invoices with no old copy take the planned value of their account."""
import csv, io, re, subprocess, sys, os
org = sys.argv[1] if len(sys.argv) > 1 else 'prod'
here = os.path.dirname(os.path.abspath(__file__))
PREFIX = re.compile(r'^\s*(Referenzcode|Referenz|Kostenstellen?|KST|Kostenträger|Reference)\s*[:\-]?\s*(\S+)\s*(.*)$', re.I | re.S)
PO = re.compile(r'bestell|\bPO\b|purchase|\border\b|auftrag', re.I)

def q(soql):
    out = subprocess.run(['sf', 'data', 'query', '-o', org, '--result-format', 'csv', '-q', soql], capture_output=True, text=True).stdout
    return list(csv.DictReader(io.StringIO(out[out.index('Id') if out.startswith('Warn') else 0:])))

def plan(cc, remark):
    cc, remark = (cc or '').strip(), (remark or '').strip()
    if cc: return cc, remark, 'CC', ''
    m = PREFIX.match(remark) if remark else None
    if m: return m.group(2).strip().rstrip(';,.'), m.group(3).strip(), 'PREFIX', ''
    if remark: return '', remark, 'REMARK-ONLY', ('PO?' if PO.search(remark) else 'OTHER')
    return '', '', 'EMPTY', ''

acc = q("SELECT Id, Name, BillingCountryCode, Cost_Center_invoicing__c, Invoice_Payment_Remark__c FROM Account WHERE Cost_Center_invoicing__c != null OR Invoice_Payment_Remark__c != null")
aplan = {}
with open(os.path.join(here, 'accounts_plan.csv'), 'w', newline='', encoding='utf-8') as f:
    w = csv.writer(f); w.writerow(['Id', 'Buyer_Reference__c', 'Buyer_Reference_Remark__c', 'rule', 'review', 'Name', 'Country', 'old_cost_center', 'old_remark'])
    for a in acc:
        ref, rem, rule, rev = plan(a['Cost_Center_invoicing__c'], a['Invoice_Payment_Remark__c'])
        aplan[a['Id']] = (ref, rem)
        w.writerow([a['Id'], ref, rem, rule, rev, a['Name'], a['BillingCountryCode'], a['Cost_Center_invoicing__c'], a['Invoice_Payment_Remark__c']])

WHERE_INV = " FROM Subscription25__Invoice__c WHERE Cost_Center_invoicing__c != null OR Payment_Remark__c != null OR Subscription25__Account__r.Cost_Center_invoicing__c != null OR Subscription25__Account__r.Invoice_Payment_Remark__c != null"
BASE = "SELECT Id, Subscription25__Invoice_Number__c, Subscription25__Account__c, Cost_Center_invoicing__c, Payment_Remark__c"
inv = q(BASE + ", Buyer_Reference__c, Buyer_Reference_Remark__c" + WHERE_INV)
if not inv:  # the new fields do not exist yet in this org (before the deploy): same query without them
    inv = q(BASE + WHERE_INV)
    for i in inv: i['Buyer_Reference__c'] = i['Buyer_Reference_Remark__c'] = ''

n = {'own copy': 0, 'from account': 0, 'already filled (skipped)': 0}
with open(os.path.join(here, 'invoices_plan.csv'), 'w', newline='', encoding='utf-8') as f:
    w = csv.writer(f); w.writerow(['Id', 'Buyer_Reference__c', 'Buyer_Reference_Remark__c', 'source', 'Invoice_Number'])
    for i in inv:
        if i['Buyer_Reference__c'] or i['Buyer_Reference_Remark__c']: n['already filled (skipped)'] += 1; continue
        if i['Cost_Center_invoicing__c'] or i['Payment_Remark__c']:
            ref, rem, rule, rev = plan(i['Cost_Center_invoicing__c'], i['Payment_Remark__c']); src = 'own copy'
        else:
            ref, rem = aplan.get(i['Subscription25__Account__c'], ('', '')); src = 'from account'
        if not ref and not rem: continue
        n[src] += 1; w.writerow([i['Id'], ref, rem, src, i['Subscription25__Invoice_Number__c']])
import collections
c = collections.Counter((r[3], r[4]) for r in csv.reader(open(os.path.join(here, 'accounts_plan.csv'), encoding='utf-8')) if r[0] != 'Id')
print('accounts:', len(acc), dict(c)); print('invoices:', n)

# load files for `sf data update bulk`: only the three columns the object has
for name in ('accounts', 'invoices'):
    rows = list(csv.DictReader(open(os.path.join(here, name + '_plan.csv'), encoding='utf-8')))
    with open(os.path.join(here, name + '_plan_load.csv'), 'w', newline='', encoding='utf-8') as f:
        w = csv.writer(f); w.writerow(['Id', 'Buyer_Reference__c', 'Buyer_Reference_Remark__c'])
        for r in rows: w.writerow([r['Id'], r['Buyer_Reference__c'], r['Buyer_Reference_Remark__c']])
