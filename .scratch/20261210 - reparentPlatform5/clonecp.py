import json,subprocess,sys
cps=json.load(open('backup_cp.json'));newc={}
for r in subprocess.run(["sf","data","query","-o","prod","-q","SELECT Id,extId__c FROM Contract WHERE AccountId='001bR00000mP8LOQA0' AND System_Platform__c='5'","--json"],capture_output=True,text=True).stdout and json.loads(subprocess.run(["sf","data","query","-o","prod","-q","SELECT Id,extId__c FROM Contract WHERE AccountId='001bR00000mP8LOQA0' AND System_Platform__c='5'","--json"],capture_output=True,text=True).stdout)['result']['records']: newc[r['extId__c']]=r['Id']
skip={'attributes','Id','Name','Subscription25__Contract__c','Subscription25__Contract__r','extId__c','External_ID__c','FinancialIdProduct__c','Subscription25__Recurring_Order__c','Parent__c','Subscription25__Mock_Decimal__c','DoActivate__c'}
def sf(*a): return subprocess.run(["sf",*a,"-o","prod"],capture_output=True,text=True)
for c in cps:
    n=c['Subscription25__Contract__r']['ContractNumber']
    if len(sys.argv)>1 and n not in sys.argv[1:]: continue
    ext=c['extId__c']
    body={k:v for k,v in c.items() if k not in skip and v is not None}
    body.update(Subscription25__Contract__c=newc[ext],extId__c=ext)
    v=" ".join(f"{k}={v}" if isinstance(v,(int,float)) and not isinstance(v,bool) else f"{k}='{str(v).lower() if isinstance(v,bool) else v}'" for k,v in body.items())
    r=sf("data","create","record","-s","Subscription25__Contract_Product__c","-v",v,"--json");d=json.loads(r.stdout)
    if r.returncode: print(n,"CREATE FAIL",d.get('message'));sf("data","update","record","-s","Subscription25__Contract_Product__c","-i",c['Id'],"-v",f"extId__c='{ext}'");print("restored");continue
    print(n,"new CP",d['result']['id'],"on",newc[ext])
