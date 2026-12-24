# READ-ONLY on prod: fleet candidates (account x product) for 4 products -> fleet_candidates.csv + fleet_create.csv
import csv,json,subprocess,collections
PRODUCTS=['All-in-one','Live volgen','Rapportages uitgebreid','Rapportage Fiscaal']
GUY='0051t000003C97tAAC'; TEXT='Prevent price increase on January 1st'
def sf(q):
    p=subprocess.run(['sf','data','query','-o','prod','-q',q,'--json'],capture_output=True,text=True)
    j=json.loads(p.stdout[p.stdout.index('{'):]); assert j['status']==0,(q,j.get('message')); return j['result']['records']
A={r['AccountId']:r for r in csv.DictReader(open('fleet_accounts.csv'))}
ids=list(A); rows=[]
pn=','.join("'%s'"%x for x in PRODUCTS)
for i in range(0,len(ids),100):
    part=','.join("'%s'"%x for x in ids[i:i+100])
    rows+=sf(f"SELECT Subscription25__Contract__r.AccountId,Subscription25__Product__c,Subscription25__Product__r.Name,Subscription25__Price__c,Subscription25__Start_Date__c FROM Subscription25__Contract_Product__c WHERE Subscription25__Contract__r.AccountId IN ({part}) AND Subscription25__Contract__r.Status='Activated' AND Subscription25__Status__c='Activated' AND Subscription25__Product__r.RecordType.DeveloperName='Subscription' AND Subscription25__Product__r.Subscription25__Cost_Type__c LIKE '%RECURRING%' AND Subscription25__Product__r.System_Platform__c INCLUDES ('5') AND Subscription25__Product__r.Name IN ({pn})")
pairs=collections.defaultdict(list)
for r in rows: pairs[(r['Subscription25__Contract__r']['AccountId'],r['Subscription25__Product__c'],r['Subscription25__Product__r']['Name'])].append((r['Subscription25__Start_Date__c'] or '',r['Subscription25__Price__c']))
pids=sorted({k[1] for k in pairs})
lp={e['Product2Id']:e['UnitPrice'] for e in sf("SELECT Product2Id,UnitPrice FROM PricebookEntry WHERE Product2Id IN (%s) AND Pricebook2.Name='2022 - NL - All - Subscriptions' AND IsActive=true AND CurrencyIsoCode='EUR'"%','.join("'%s'"%x for x in pids))}
exist=set()
for i in range(0,len(ids),100):
    for d in sf("SELECT Account__c,Product__c FROM Product_Discount__c WHERE Account__c IN (%s)"%','.join("'%s'"%x for x in ids[i:i+100])): exist.add((d['Account__c'],d['Product__c']))
rep=[];create=[];cnt=collections.Counter()
for (acc,pid,name),v in sorted(pairs.items(),key=lambda kv:(A[kv[0][0]]['Account'],kv[0][2])):
    prices=sorted({p for _,p in v}); latest=sorted(v)[-1][1]; l=lp.get(pid)
    st=[]
    if (acc,pid) in exist: st.append('ALREADY_HAS_DISCOUNT')
    if l is None: st.append('NO_LIST_PRICE')
    if len(prices)>1: st.append('MIXED_PRICES (latest used taken)')
    if not st: st.append('OK')
    disc=None if not l else round((1-latest/l)*100,6)
    if disc is not None and disc<0: st.append('PRICE_ABOVE_LIST'); 
    for s in st: cnt[s]+=1
    rep.append([A[acc]['Debtor'],A[acc]['Account'],name,len(v),'/'.join(f'{p:g}' for p in prices),latest,l,disc,';'.join(st)])
    if l is not None and (acc,pid) not in exist and (disc is None or disc>=0):
        create.append({'Account__c':acc,'Product__c':pid,'From_Quantity_1__c':1,'From_Discount_1__c':max(0,disc),'isFixedPrice__c':'true','FixedPriceUntil__c':'2027-02-01','ApprovalComments__c':TEXT,'OwnerId':GUY})
with open('fleet_candidates.csv','w',newline='') as f:
    w=csv.writer(f,lineterminator='\n'); w.writerow(['Debtor','Account','Product','Contracts','ContractPrices','LatestPrice','ListPrice','DiscountPct','Check']); w.writerows(rep)
with open('fleet_create.csv','w',newline='') as f:
    w=csv.DictWriter(f,fieldnames=list(create[0]),lineterminator='\n'); w.writeheader(); w.writerows(create)
print(len(rep),'account x product pairs;',len(create),'in create file;',dict(cnt))
print(collections.Counter(r[2] for r in rep))
for r in rep: print(f"{r[0]} | {r[1][:30]:30} | {r[2][:22]:22} | n={r[3]:3} | prices {r[4]:24} | latest {r[5]:g} | list {r[6]} | disc {r[7]} | {r[8]}")
