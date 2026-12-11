import json,subprocess,sys
def q(s):
    r=subprocess.run(["sf","data","query","-o","prod","-q",s,"--json"],capture_output=True,text=True)
    return json.loads(r.stdout)['result']['records']
def inl(ids): return ",".join("'%s'"%i for i in ids)
OLD='0011t00000G837qAAB'
con=[r['Id'] for r in q(f"SELECT Id FROM Contract WHERE AccountId='{OLD}' AND System_Platform__c='5'")]
orders=q(f"SELECT Id,AccountId,Subscription25__Invoice__c,Subscription25__Reseller_Customer__c FROM Order WHERE Contract__c IN ({inl(con)})")
inv=sorted({o['Subscription25__Invoice__c'] for o in orders if o['Subscription25__Invoice__c']})
print("contracts",len(con),"orders",len(orders),"invoices",len(inv),"orders w/o invoice",sum(1 for o in orders if not o['Subscription25__Invoice__c']))
print("order acct != old:",[o['Id'] for o in orders if o['AccountId']!=OLD][:5])
# invoices shared with orders from other contracts
shared=q(f"SELECT Subscription25__Invoice__c inv,COUNT(Id) n FROM Order WHERE Subscription25__Invoice__c IN ({inl(inv)}) AND (Contract__c NOT IN ({inl(con)}) OR Contract__c = null) GROUP BY Subscription25__Invoice__c") if inv else []
print("invoices shared w/ other-contract orders:",len(shared),[ (s['inv'],s['n']) for s in shared][:10])
ii=q(f"SELECT Id,Name,Subscription25__Account__c,Account_Contract__c,Subscription25__Status__c FROM Subscription25__Invoice__c WHERE Id IN ({inl(inv)})")
from collections import Counter
print(Counter((i['Subscription25__Account__c'],i['Account_Contract__c']) for i in ii))
print(Counter(i['Subscription25__Status__c'] for i in ii))
json.dump({'contracts':con,'orders':[o['Id'] for o in orders],'invoices':inv},open('plan.json','w'))
