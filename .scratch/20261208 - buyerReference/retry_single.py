# Retry bulk-failed invoices one by one via REST (the package BeforeUpdate trigger NPEs in bulk context, not per record).
import csv,json,subprocess,sys,tempfile,os
from concurrent.futures import ThreadPoolExecutor
org,failed,out=sys.argv[1:4]
rows=list(csv.DictReader(open(failed,encoding='utf-8')))
def one(r):
    body={k:(r[k] or None) for k in ('Buyer_Reference_Label__c','Buyer_Reference__c','Buyer_Reference_Remark__c')}
    q=subprocess.run(['sf','api','request','rest','-o',org,'-X','PATCH','--body','-',f'/services/data/v66.0/sobjects/Subscription25__Invoice__c/{r["Id"]}'],capture_output=True,text=True,input=json.dumps(body))
    ok=(q.returncode==0 and 'errorCode' not in q.stdout and 'ERROR' not in q.stderr.upper().replace('WARNING',''))
    return (r['Id'],ok,(q.stdout+q.stderr)[-300:].replace('\n',' '))
with ThreadPoolExecutor(6) as ex: res=list(ex.map(one,rows))
w=csv.writer(open(out,'w',newline='',encoding='utf-8')); w.writerow(['Id','ok','detail'])
for r in res: w.writerow([r[0],r[1],'' if r[1] else r[2]])
print('ok',sum(1 for r in res if r[1]),'failed',sum(1 for r in res if not r[1]))
