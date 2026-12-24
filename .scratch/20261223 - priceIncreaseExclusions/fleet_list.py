# READ-ONLY: fleet (platform 5) accounts without a product discount, from the no-discount account list (3_*.csv)
import csv,json,subprocess,collections
def sf(q):
    p=subprocess.run(['sf','data','query','-o','prod','-q',q,'--json'],capture_output=True,text=True)
    j=json.loads(p.stdout[p.stdout.index('{'):]); assert j['status']==0,(q,j.get('message')); return j['result']['records']
A={r['AccountId']:r for r in csv.DictReader(open('3_accounts_without_product_discount.csv'))}
ids=list(A); rows=[]
for i in range(0,len(ids),100):
    part=','.join("'%s'"%x for x in ids[i:i+100])
    rows+=sf(f"SELECT Subscription25__Contract__r.AccountId,Subscription25__Product__c,Subscription25__Product__r.Name,Subscription25__Price__c,Subscription25__Quantity__c FROM Subscription25__Contract_Product__c WHERE Subscription25__Contract__r.AccountId IN ({part}) AND Subscription25__Contract__r.Status='Activated' AND Subscription25__Status__c='Activated' AND Subscription25__Product__r.RecordType.DeveloperName='Subscription' AND Subscription25__Product__r.Subscription25__Cost_Type__c LIKE '%RECURRING%' AND Subscription25__Product__r.System_Platform__c INCLUDES ('5')")
agg=collections.defaultdict(lambda: collections.defaultdict(list))
for r in rows: agg[r['Subscription25__Contract__r']['AccountId']][r['Subscription25__Product__r']['Name']].append(r['Subscription25__Price__c'])
out=[]
for a,prods in agg.items():
    n=sum(len(v) for v in prods.values())
    out.append([A[a]['Debtor'],A[a]['Name'],a,n,len(prods),'; '.join(f"{p} x{len(v)} @ {'/'.join(sorted({str(x) for x in v}))}" for p,v in sorted(prods.items()))])
out.sort(key=lambda r:-r[3])
with open('fleet_accounts.csv','w',newline='') as f:
    w=csv.writer(f,lineterminator='\n'); w.writerow(['Debtor','Account','AccountId','ActiveContractProducts','Products','Detail']); w.writerows(out)
print(len(out),'accounts,',sum(r[3] for r in out),'active contract products')
for r in out: print(f"{r[0]} | {r[1][:38]:38} | {r[3]:4} | {r[4]} products")
