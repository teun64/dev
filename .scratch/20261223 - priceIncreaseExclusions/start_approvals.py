import csv,json,subprocess,sys,time,collections
ids=json.load(open('candidate_created_ids.json')); SUB='0053W000001lawPQAQ'; SALES='0053W000000NosFQAS'; FIN='0051t000002S8X4AAK'
a,b=int(sys.argv[1]),int(sys.argv[2]); part=ids[a:b]
fn=f'approvals_{a}_{b}.csv'
with open(fn,'w',newline='') as f:
    w=csv.writer(f,lineterminator='\n'); w.writerow(['Id','ApprovalSubmitter__c','ApprovalSales__c','ApprovalFinance__c','doApproval__c']); [w.writerow([i,SUB,SALES,FIN,'true']) for i in part]
p=subprocess.run(['sf','data','update','bulk','-o','prod','-s','Product_Discount__c','-f',fn,'-w','20','--json'],capture_output=True,text=True)
print('bulk rc',p.returncode,p.stdout[-300:].replace('\n',' ') if p.returncode else '')
time.sleep(25)
q="SELECT Status__c,IsActive__c,doApproval__c,COUNT(Id) n FROM Product_Discount__c WHERE Id IN (%s) GROUP BY Status__c,IsActive__c,doApproval__c"%','.join(repr(i) for i in part)
r=subprocess.run(['sf','data','query','-o','prod','-q',q,'--json'],capture_output=True,text=True); print([(x['Status__c'],x['IsActive__c'],x['doApproval__c'],x['n']) for x in json.loads(r.stdout[r.stdout.index('{'):])['result']['records']])
