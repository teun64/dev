import csv,json,subprocess,collections,re
COLOR=re.compile(r'(?<![A-Za-z])(Mi)?(Azure|Black|Blue|Green|Grey|Navy|Orange|White|Yellow)',re.I)
def sf(q):
    p=subprocess.run(['sf','data','query','-o','prod','-q',q,'--json'],capture_output=True,text=True)
    j=json.loads(p.stdout[p.stdout.index('{'):]); assert j['status']==0,j.get('message'); return j['result']['records']
F="Id,Subscription25__Status__c,Subscription25__Contract__c,Subscription25__Contract__r.StartDate,Subscription25__Contract__r.AccountId,Subscription25__Start_Date__c,Subscription25__Product__c,Subscription25__Product__r.Name,Subscription25__Product__r.System_Platform__c"
W="Subscription25__Status__c IN ('Activated','Closed') AND CALENDAR_MONTH(Subscription25__Contract__r.StartDate)=1 AND DAY_IN_MONTH(Subscription25__Contract__r.StartDate)<=9"
def pull(accs,extra=''):
    out=[]
    accs=sorted(accs)
    for i in range(0,len(accs),100):
        ids=','.join("'%s'"%a for a in accs[i:i+100])
        out+=sf(f"SELECT {F} FROM Subscription25__Contract_Product__c WHERE Subscription25__Contract__r.AccountId IN ({ids}) AND {W} {extra}")
    return out
rowsA=[r for r in csv.DictReader(open('2_product_discounts.csv')) if r['IsFixedPrice']=='False']
accA={r['AccountId'] for r in rowsA}
pair=set()
for i in range(0,len(rowsA),150):
    ids=','.join("'%s'"%r['Id'] for r in rowsA[i:i+150])
    for x in sf(f"SELECT Account__c,Product__c FROM Product_Discount__c WHERE Id IN ({ids})"): pair.add((x['Account__c'],x['Product__c']))
A=[c for c in pull(accA) if (c['Subscription25__Contract__r']['AccountId'],c['Subscription25__Product__c']) in pair]
accB=[r['AccountId'] for r in csv.DictReader(open('3_accounts_without_product_discount.csv'))]
base="AND Subscription25__Product__r.RecordType.DeveloperName='Subscription' AND Subscription25__Product__r.Subscription25__Cost_Type__c LIKE '%RECURRING%'"
Ball=pull(accB,base)
B=[c for c in Ball if COLOR.search(c['Subscription25__Product__r']['Name'])]
B2=[c for c in Ball if c not in B and '5' in (c['Subscription25__Product__r'].get('System_Platform__c') or '').split(';')]
def rep(l,label):
    d=lambda c:c['Subscription25__Contract__r']['StartDate']
    ct=lambda s:len({c['Subscription25__Contract__c'] for c in l if (s is None or c['Subscription25__Status__c']==s)})
    print(f"{label}: Activated {ct('Activated')}, Closed {ct('Closed')}, total {ct(None)}, accounts {len({c['Subscription25__Contract__r']['AccountId'] for c in l})}")
    print('   start year',sorted(collections.Counter(d(c)[:4] for c in {c['Subscription25__Contract__c']:c for c in l}.values()).items()))
    print('   contract start 2027-01-01..09:',len({c['Subscription25__Contract__c'] for c in l if d(c).startswith('2027')}))
rep(A,'A (902 discounts)'); rep(B,'B colour, no discount'); rep(B2,'B2 fleet, no discount')
