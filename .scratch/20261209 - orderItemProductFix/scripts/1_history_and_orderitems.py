import json,subprocess,csv
def q(soql):
    o=subprocess.run(['sf','data','query','-o','prod','-q',soql,'--json'],capture_output=True,text=True,cwd='/Users/teun/MVSC/dev')
    j=json.loads(o.stdout)
    if j['status']!=0: raise Exception(j.get('message'))
    return j['result']['records']
def chunks(l,n=150):
    for i in range(0,len(l),n): yield l[i:i+n]
def inl(l): return ",".join("'%s'"%x for x in l)
h=json.load(open('hist.json'))['result']['records']
chg={}
for x in h:
    if str(x['OldValue']).startswith('01t'):
        chg.setdefault(x['ParentId'],{})['oldId']=x['OldValue'];chg[x['ParentId']]['newId']=x['NewValue'];chg[x['ParentId']]['at']=x['CreatedDate']
    else:
        chg.setdefault(x['ParentId'],{})['oldN']=x['OldValue'];chg[x['ParentId']]['newN']=x['NewValue']
cps=[]
for c in chunks(list(chg)):
    cps+=q("SELECT Id,Name,Subscription25__Contract__c,Subscription25__Contract__r.ContractNumber,Subscription25__Status__c,Subscription25__Termination_Date__c,Subscription25__Product__c,Is_Base_Service__c FROM Subscription25__Contract_Product__c WHERE Id IN (%s)"%inl(c))
cpm={c['Id']:c for c in cps}
contracts=sorted({c['Subscription25__Contract__c'] for c in cps})
allcps=[]
for c in chunks(contracts):
    allcps+=q("SELECT Id,Name,Subscription25__Contract__c,Subscription25__Contract__r.ContractNumber,Subscription25__Status__c,Subscription25__Termination_Date__c,Subscription25__Product__r.Name,Is_Base_Service__c FROM Subscription25__Contract_Product__c WHERE Subscription25__Contract__c IN (%s)"%inl(c))
ois=[]
for c in chunks(contracts,100):
    ois+=q("SELECT Id,OrderId,Order.OrderNumber,Order.EffectiveDate,Order.Contract__c,Product2Id,Product2.Name,ServiceDate,EndDate,UnitPrice,Subscription25__Recurring_Order_Product__c FROM OrderItem WHERE Order.Contract__c IN (%s) ORDER BY Order.EffectiveDate DESC"%inl(c))
json.dump({'chg':chg,'cps':cps,'allcps':allcps,'ois':ois},open('data.json','w'))
print(len(chg),len(cps),len(contracts),len(allcps),len(ois))
