#!/usr/bin/env python3
"""Batch 2: Status__c=Activated (IsActive follows) for the batch-1 records, except the 6 Amstel (Preparation before) and any record failing the price check. DRY RUN unless --execute."""
import csv,glob,json,subprocess,sys,time
EXEC='--execute' in sys.argv
snap=sorted(glob.glob('batch1_snapshot_before_*.csv'))[-1]
R=list(csv.DictReader(open(snap)))
skip={r['Id'] for r in R if r['Status__c']=='Preparation'}
def sf(q):
    p=subprocess.run(['sf','data','query','-o','prod','-q',q,'--json'],capture_output=True,text=True)
    j=json.loads(p.stdout[p.stdout.index('{'):]); assert j['status']==0,j.get('message'); return j['result']['records']
live=[]
ids=[r['Id'] for r in R]
for i in range(0,len(ids),150):
    live+=sf("SELECT Id,Status__c,IsActive__c,isFixedPrice__c,BasePrice__c,From_Discount_1__c,FixedPrice_1__c,FixedPriceUntil__c FROM Product_Discount__c WHERE Id IN (%s)"%','.join(repr(x) for x in ids[i:i+150]))
bad=[];todo=[]
for x in live:
    if x['Id'] in skip: continue
    d=x['From_Discount_1__c'] or 0;b=x['BasePrice__c'];f=x['FixedPrice_1__c']
    exp=None if (b is None or (d!=0 and abs(d)<=1)) else round(b*(1-(d/100 if d!=0 else 0)),2)   # |d|<=1 (not 0) = threshold bug: hold for manual check
    ok=x['isFixedPrice__c'] and x['Status__c']=='Preparation' and not x['IsActive__c'] and exp is not None and f is not None and abs(f-exp)<=0.011 and x['FixedPriceUntil__c']=='2027-02-01'
    (todo if ok else bad).append(x)
print('to activate',len(todo),'| held back for price/state check',len(bad),'| Amstel skipped',len(skip))
for x in bad: print('  HOLD',x['Id'],x['Status__c'],x['IsActive__c'],'base',x['BasePrice__c'],'d1',x['From_Discount_1__c'],'FP1',x['FixedPrice_1__c'])
fn='batch2_activate.csv'
with open(fn,'w',newline='') as f:
    w=csv.writer(f,lineterminator='\n'); w.writerow(['Id','Status__c']); [w.writerow([x['Id'],'Activated']) for x in todo]
if EXEC:
    p=subprocess.run(['sf','data','update','bulk','-o','prod','-s','Product_Discount__c','-f',fn,'-w','30','--json'],capture_output=True,text=True)
    j=json.loads(p.stdout[p.stdout.index('{'):]); res=j.get('result',{})
    if p.returncode!=0 or not res: sys.exit('BULK JOB FAILED: '+str(j.get('message'))[:400])
    print({k:res.get(k) for k in ('numberRecordsProcessed','numberRecordsFailed','state')})
else: print('dry run only')
