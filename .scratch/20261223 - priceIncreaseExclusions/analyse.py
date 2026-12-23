import csv, json, re, subprocess, xml.etree.ElementTree as ET, zipfile, sys
ORG='prod'
NS={'m':'http://schemas.openxmlformats.org/spreadsheetml/2006/main'}
COLOR=re.compile(r'(?<![A-Za-z])(Mi)?(Azure|Black|Blue|Green|Grey|Navy|Orange|White|Yellow)',re.I)

def sf(q):
    p=subprocess.run(['sf','data','query','-o',ORG,'-q',q,'--json'],capture_output=True,text=True)
    j=json.loads(p.stdout[p.stdout.index('{'):])
    if j.get('status')!=0: raise SystemExit(str(j.get('message'))[:400])
    return j['result']['records']
def chunks(l,n=150):
    for i in range(0,len(l),n): yield l[i:i+n]
def q_in(tmpl,ids):
    out=[]
    for c in chunks(sorted(ids)):
        out+=sf(tmpl.format(ids=','.join("'%s'"%i for i in c)))
    return out

# 1 debtors with Nee on 'Werklijst per 2026' (sheet1), columns A (debtor) and D (Verhogen)
z=zipfile.ZipFile('/Users/teun/Downloads/Abo verhoging 2026.xlsx')
ss=[''.join(t.text or '' for t in si.iter('{%s}t'%NS['m'])) for si in ET.fromstring(z.read('xl/sharedStrings.xml'))]
debt=[]
for r in ET.fromstring(z.read('xl/worksheets/sheet1.xml')).findall('.//m:row',NS):
    d={}
    for c in r.findall('m:c',NS):
        v=c.find('m:v',NS)
        if v is None: continue
        d[re.match(r'[A-Z]+',c.get('r')).group()]=ss[int(v.text)] if c.get('t')=='s' else v.text
    if d.get('D','').strip().lower()=='nee' and d.get('A'): debt.append(d['A'].strip())
debt=['12241452' if d=='12127781' else d for d in debt]  # sheet has old number for Driebond Autolease B.V.
debt_u=sorted(set(debt)); print('Nee rows',len(debt),'unique',len(debt_u))

# 2 accounts
accs=q_in("SELECT Id,Name,FinancialDebtorNumber__c FROM Account WHERE FinancialDebtorNumber__c IN ({ids})",debt_u)
by_debt={}
for a in accs: by_debt.setdefault(a['FinancialDebtorNumber__c'],[]).append(a)
missing=[d for d in debt_u if d not in by_debt]
dups={d:v for d,v in by_debt.items() if len(v)>1}
print('accounts',len(accs),'missing debtors',len(missing),'debtors with >1 account',len(dups))
acc_ids={a['Id']:a for a in accs}
def w(name,rows,cols):
    with open(name,'w',newline='') as f:
        cw=csv.writer(f); cw.writerow(cols); cw.writerows(rows)
w('1_missing_debtors.csv',[[d] for d in missing],['DebtorNumber'])
w('1_duplicate_debtors.csv',[[d,a['Id'],a['Name']] for d,v in dups.items() for a in v],['DebtorNumber','AccountId','Name'])

# 3 product discounts (Subscription RT, Cost type RECURRING), then colour filter
pds=q_in("SELECT Id,Account__c,Product__c,Product__r.Name,Product__r.ProductCode,Product__r.System_Platform__c,IsActive__c,isFixedPrice__c,Status__c,From_Quantity_1__c,From_Discount_1__c,FixedPrice_1__c,BasePrice__c FROM Product_Discount__c WHERE Account__c IN ({ids}) AND Product__r.RecordType.DeveloperName='Subscription' AND Product__r.Subscription25__Cost_Type__c LIKE '%RECURRING%'",set(acc_ids))
pd_all=len(pds)
def keep_pd(p):
    plat=set((p['Product__r'].get('System_Platform__c') or '').split(';'))
    if '5' in plat: return True                      # fleet: all products
    if '1' in plat: return bool(COLOR.search(p['Product__r']['Name']))  # security platform: colours only
    return False
import collections
print('platform mix',collections.Counter(p['Product__r'].get('System_Platform__c') for p in pds))
pds_dropped=[p for p in pds if not keep_pd(p)]
pds=[p for p in pds if keep_pd(p)]
print('dropped',len(pds_dropped),collections.Counter(p['Product__r'].get('System_Platform__c') for p in pds_dropped))
print('product discounts (subscription+recurring)',pd_all,'after colour filter',len(pds))
w('2_product_discounts.csv',[[p['Id'],p['Account__c'],acc_ids[p['Account__c']]['FinancialDebtorNumber__c'],acc_ids[p['Account__c']]['Name'],p['Product__r']['Name'],p['Product__r'].get('System_Platform__c'),p['IsActive__c'],p['isFixedPrice__c'],p['Status__c'],p['From_Quantity_1__c'],p['From_Discount_1__c'],p['FixedPrice_1__c'],p['BasePrice__c']] for p in pds],['Id','AccountId','Debtor','Account','Product','Platform','IsActive','IsFixedPrice','Status','Qty1','Disc1','Fixed1','Base'])
with_pd={p['Account__c'] for p in pds}
no_pd=[a for a in accs if a['Id'] not in with_pd]
print('accounts without product discounts',len(no_pd))
w('3_accounts_without_product_discount.csv',[[a['Id'],a['FinancialDebtorNumber__c'],a['Name']] for a in no_pd],['AccountId','Debtor','Name'])

# 4 contract products on activated contracts, not yet covered by a discount
cps=q_in("SELECT Id,Subscription25__Contract__c,Subscription25__Contract__r.AccountId,Subscription25__Contract__r.ContractNumber,Subscription25__Product__c,Subscription25__Product__r.Name,Subscription25__Product__r.ProductCode,Subscription25__Price__c,Subscription25__Quantity__c,Subscription25__Status__c,Subscription25__End_Date__c,Subscription25__Termination_Date__c,CurrencyIsoCode FROM Subscription25__Contract_Product__c WHERE Subscription25__Contract__r.AccountId IN ({ids}) AND Subscription25__Contract__r.Status='Activated' AND Subscription25__Status__c='Activated' AND Subscription25__Product__r.RecordType.DeveloperName='Subscription' AND Subscription25__Product__r.Subscription25__Cost_Type__c LIKE '%RECURRING%'",set(acc_ids))
cp_all=len(cps)
cps=[c for c in cps if COLOR.search(c['Subscription25__Product__r']['Name'])]
have={(p['Account__c'],p['Product__c']) for p in pds}
new={}
for c in cps:
    acc=c['Subscription25__Contract__r']['AccountId']; prod=c['Subscription25__Product__c']
    if (acc,prod) in have: continue
    new.setdefault((acc,prod),[]).append(c)
print('contract products',cp_all,'colour',len(cps),'candidate (account,product) pairs',len(new))
rows=[];conf=0
for (acc,prod),l in new.items():
    prices={x['Subscription25__Price__c'] for x in l}
    if len(prices)>1: conf+=1
    c=l[0]; a=acc_ids[acc]
    rows.append([acc,a['FinancialDebtorNumber__c'],a['Name'],prod,c['Subscription25__Product__r']['Name'],c['Subscription25__Product__r']['ProductCode'],len(l),sum(x['Subscription25__Quantity__c'] or 0 for x in l),';'.join(str(p) for p in sorted(prices,key=lambda v:(v is None,v))),c['CurrencyIsoCode'],1,0,'true','Preparation'])
rows.sort(key=lambda r:(r[1],r[4]))
w('4_candidate_product_discounts.csv',rows,['AccountId','Debtor','Account','ProductId','Product','ProductCode','ContractProducts','TotalQty','Price(s)_on_contract','Currency','From_Quantity_1','From_Discount_1','isFixedPrice','Status'])
print('pairs with more than one distinct price',conf)
colour_names=sorted({c['Subscription25__Product__r']['Name'] for c in cps}|set())
open('colour_products_used.txt','w').write('\n'.join(colour_names))
no_cand={a['Id'] for a in accs}-{r[0] for r in rows}-with_pd
print('accounts with neither discount nor candidate',len(no_cand))
w('5_accounts_nothing_to_do.csv',[[a['Id'],a['FinancialDebtorNumber__c'],a['Name']] for a in accs if a['Id'] in no_cand],['AccountId','Debtor','Name'])
