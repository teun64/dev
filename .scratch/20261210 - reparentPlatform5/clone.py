import json,subprocess,sys
N='001bR00000mP8LOQA0'
recs={r['ContractNumber']:r for r in json.load(open('backup_contracts_full.json'))}
skip={'attributes','Id','ContractNumber','AccountId','Status','StatusCode','extId__c','ActivatedDate','ActivatedById'}
def sf(*a):
    r=subprocess.run(["sf",*a,"-o","prod"],capture_output=True,text=True);return r
def run(num):
    c=recs[num]
    r=sf("data","update","record","-s","Contract","-i",c['Id'],"-v","extId__c=''")
    print(num,"clear old",r.returncode)
    if r.returncode: print(r.stdout[-300:]);return
    body={k:v for k,v in c.items() if k not in skip and v is not None and not k.endswith('Geocode') and 'Accuracy' not in k}
    body.update(AccountId=N,Status='Draft',extId__c=c['extId__c'])
    r=sf("data","create","record","-s","Contract","-v"," ".join(f"{k}='{str(v)}'" if not isinstance(v,(int,float)) else f"{k}={v}" for k,v in body.items()),"--json")
    d=json.loads(r.stdout)
    if r.returncode: print("CREATE FAIL",d.get('message'));sf("data","update","record","-s","Contract","-i",c['Id'],"-v",f"extId__c='{c['extId__c']}'");print("restored old");return
    print(num,"new",d['result']['id']);return d['result']['id']
if __name__=="__main__":
    for n in sys.argv[1:]: run(n)
