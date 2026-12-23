import csv,json,subprocess,collections,re
COLOR=re.compile(r'(?<![A-Za-z])(Mi)?(Azure|Black|Blue|Green|Grey|Navy|Orange|White|Yellow)',re.I)
accs=[r['AccountId'] for r in csv.DictReader(open('3_accounts_without_product_discount.csv'))]
print('accounts',len(accs))
def sf(q):
    p=subprocess.run(['sf','data','query','-o','prod','-q',q,'--json'],capture_output=True,text=True)
    j=json.loads(p.stdout[p.stdout.index('{'):]); assert j['status']==0,j.get('message'); return j['result']['records']
cps=[]
for i in range(0,len(accs),100):
    ids=','.join("'%s'"%a for a in accs[i:i+100])
    cps+=sf(f"SELECT Id,Subscription25__Status__c,Subscription25__Contract__c,Subscription25__Contract__r.Status,Subscription25__Contract__r.AccountId,Subscription25__Product__r.Name,Subscription25__Product__r.System_Platform__c FROM Subscription25__Contract_Product__c WHERE Subscription25__Contract__r.AccountId IN ({ids}) AND Subscription25__Product__r.RecordType.DeveloperName='Subscription' AND Subscription25__Product__r.Subscription25__Cost_Type__c LIKE '%RECURRING%' AND Subscription25__Status__c IN ('Activated','Closed')")
def rep(label,l):
    print(label)
    for st in ('Activated','Closed'):
        s=[c for c in l if c['Subscription25__Status__c']==st]
        print(f"  {st}: CPs {len(s)}, contracts {len({c['Subscription25__Contract__c'] for c in s})}, accounts {len({c['Subscription25__Contract__r']['AccountId'] for c in s})}")
    print(f"  total contracts {len({c['Subscription25__Contract__c'] for c in l})}, accounts {len({c['Subscription25__Contract__r']['AccountId'] for c in l})}")
col=[c for c in cps if COLOR.search(c['Subscription25__Product__r']['Name'])]
rep('Colour products (candidate rule)',col)
f5=[c for c in cps if '5' in (c['Subscription25__Product__r'].get('System_Platform__c') or '').split(';') and c not in col]
rep('Extra: platform 5 (fleet) products without colour',f5)
rest=[c for c in cps if c not in col and c not in f5]
rep('Other recurring subscription products (not colour, not fleet)',rest)
