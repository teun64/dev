# Prepare the B records (new Product_Discount__c). READ-ONLY on prod: writes candidate_create.csv + candidate_report.csv
import csv,json,subprocess,collections
GUY='0051t000003C97tAAC'; TEXT='Prevent price increase on January 1st'
def sf(q):
    p=subprocess.run(['sf','data','query','-o','prod','-q',q,'--json'],capture_output=True,text=True)
    j=json.loads(p.stdout[p.stdout.index('{'):]); assert j['status']==0,(q,j.get('message')); return j['result']['records']
C=list(csv.DictReader(open('4_candidate_product_discounts.csv')))
accs=sorted({r['AccountId'] for r in C}); prods=sorted({r['ProductId'] for r in C})
def inq(ids): return ','.join("'%s'"%i for i in ids)
acc={}
for i in range(0,len(accs),150):
    for a in sf(f"SELECT Id,Reseller_Name__c,Relation_type__c FROM Account WHERE Id IN ({inq(accs[i:i+150])})"): acc[a['Id']]=a
# existing discount on same account+product (compound key must stay unique)
exist=set()
for i in range(0,len(accs),150):
    for d in sf(f"SELECT Account__c,Product__c FROM Product_Discount__c WHERE Account__c IN ({inq(accs[i:i+150])})"): exist.add((d['Account__c'],d['Product__c']))
# list prices: active pricebook of type Subscriptions per reseller
pbs={}
for p in sf("SELECT Id,Reseller__c FROM Pricebook2 WHERE Type__c='Subscriptions' AND IsActive=true AND Market__c=null"): pbs.setdefault(p['Reseller__c'],[]).append(p['Id'])
price={}
for res,ids in pbs.items():
    cur='GBP' if res=='6' else 'EUR'
    for i in range(0,len(prods),150):
        for e in sf(f"SELECT Pricebook2Id,Product2Id,UnitPrice FROM PricebookEntry WHERE Pricebook2Id IN ({inq(ids)}) AND Product2Id IN ({inq(prods[i:i+150])}) AND IsActive=true AND CurrencyIsoCode='{cur}'"): price[(res,e['Product2Id'])]=e['UnitPrice']
rep=[];create=[];cnt=collections.Counter()
for r in C:
    a=acc[r['AccountId']]; res=a['Reseller_Name__c']; lp=price.get((res,r['ProductId']))
    cps=[float(x) for x in r['Price(s)_on_contract'].split(';') if x not in ('','None')]
    status=[]
    if (r['AccountId'],r['ProductId']) in exist: status.append('ALREADY_HAS_DISCOUNT')
    if lp is None: status.append('NO_LIST_PRICE (rbb would reset fixed price)')
    if len(cps)>1: status.append('MULTIPLE_CONTRACT_PRICES')
    elif lp is not None and cps and abs(cps[0]-lp)>0.005: status.append('CONTRACT_PRICE_DIFFERS_FROM_LIST')
    if not status: status=['OK']
    for s in status: cnt[s]+=1
    rep.append([r['Debtor'],r['Account'],res,r['Product'],r['ContractProducts'],r['Price(s)_on_contract'],lp,';'.join(status)])
    if status==['OK']: create.append({'Account__c':r['AccountId'],'Product__c':r['ProductId'],'From_Quantity_1__c':1,'From_Discount_1__c':0,'isFixedPrice__c':'true','FixedPriceUntil__c':'2027-02-01','ApprovalComments__c':TEXT,'OwnerId':GUY})
with open('candidate_report.csv','w',newline='') as f:
    w=csv.writer(f,lineterminator='\n'); w.writerow(['Debtor','Account','Reseller','Product','ContractProducts','ContractPrices','ListPrice','Check']); w.writerows(rep)
with open('candidate_create.csv','w',newline='') as f:
    w=csv.DictWriter(f,fieldnames=list(create[0]),lineterminator='\n'); w.writeheader(); w.writerows(create)
print('candidates',len(C),'| clean (in create file)',len(create)); print(dict(cnt))
print('resellers',collections.Counter(acc[r['AccountId']]['Reseller_Name__c'] for r in C))
