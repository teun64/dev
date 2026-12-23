import csv,json,subprocess,collections
rows=[r for r in csv.DictReader(open('2_product_discounts.csv')) if r['IsFixedPrice']=='False']
print('records to fix',len(rows),'accounts',len({r['AccountId'] for r in rows}))
pd_ids={r['Id'] for r in rows}
def sf(q):
    p=subprocess.run(['sf','data','query','-o','prod','-q',q,'--json'],capture_output=True,text=True)
    j=json.loads(p.stdout[p.stdout.index('{'):]); assert j['status']==0,j.get('message'); return j['result']['records']
# need ProductId per discount
accs=sorted({r['AccountId'] for r in rows}); pair={}
for i in range(0,len(rows),150):
    ids=','.join("'%s'"%r['Id'] for r in rows[i:i+150])
    for x in sf(f"SELECT Id,Account__c,Product__c FROM Product_Discount__c WHERE Id IN ({ids})"): pair[(x['Account__c'],x['Product__c'])]=x['Id']
cps=[]
for i in range(0,len(accs),100):
    ids=','.join("'%s'"%a for a in accs[i:i+100])
    cps+=sf(f"SELECT Id,Subscription25__Status__c,Subscription25__Contract__c,Subscription25__Contract__r.Status,Subscription25__Contract__r.AccountId,Subscription25__Product__c FROM Subscription25__Contract_Product__c WHERE Subscription25__Contract__r.AccountId IN ({ids})")
m=[c for c in cps if (c['Subscription25__Contract__r']['AccountId'],c['Subscription25__Product__c']) in pair]
print('pairs',len(pair))
print('contract products by status',collections.Counter(c['Subscription25__Status__c'] for c in m))
for st in ('Activated','Closed'):
    s=[c for c in m if c['Subscription25__Status__c']==st]
    print(st,'CPs',len(s),'distinct contracts',len({c['Subscription25__Contract__c'] for c in s}),'accounts',len({c['Subscription25__Contract__r']['AccountId'] for c in s}))
    print('  contract status',collections.Counter(c['Subscription25__Contract__r']['Status'] for c in s))
ac=[c for c in m if c['Subscription25__Status__c'] in('Activated','Closed')]
print('Activated+Closed CPs',len(ac),'contracts',len({c['Subscription25__Contract__c'] for c in ac}))
hit={(c['Subscription25__Contract__r']['AccountId'],c['Subscription25__Product__c']) for c in ac}
print('discount pairs with an Activated/Closed CP',len(hit),'without',len(pair)-len(hit))
