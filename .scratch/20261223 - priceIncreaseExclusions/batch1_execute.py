#!/usr/bin/env python3
"""Batch 1: set isFixedPrice__c=true on the 790 existing discounts. DRY RUN unless --execute.
Order: (1) all 790 isFixedPrice=true + FixedPriceUntil__c=2027-02-01 + comment (field must be deployed to prod first) -> (2) verify. FALK doApproval__c is left alone (decision 12-23).
Batch 2 (not here): Status=Activated on everything except the 6 Amstel records, only after verify passes."""
import csv,glob,json,subprocess,sys,time,collections
EXEC='--execute' in sys.argv
TEXT='Prevent price increase on January 1st'
snap=sorted(glob.glob('batch1_snapshot_before_*.csv'))[-1]
R=list(csv.DictReader(open(snap)))
falk=[r for r in R if r['doApproval__c']=='True' and r['Status__c']=='Activated']     # 8 FALK NEXUS
amstel=[r for r in R if r['Status__c']=='Preparation']                                 # 6, stay out of batch 2
assert len(R)==790 and len(falk)==8 and len(amstel)==6,(len(R),len(falk),len(amstel))
def comment(r):  # new text in front of an existing justification
    old=(r['ApprovalComments__c'] or '').strip()
    return TEXT if not old else (old if old.startswith(TEXT) else f"{TEXT} | {old}")
def bulk(name,rows,cols):
    fn=f'{name}.csv'
    with open(fn,'w',newline='') as f:
        w=csv.DictWriter(f,fieldnames=cols,lineterminator='\n'); w.writeheader(); w.writerows(rows)
    print(f'{name}: {len(rows)} rows')
    if EXEC:
        p=subprocess.run(['sf','data','update','bulk','-o','prod','-s','Product_Discount__c','-f',fn,'-w','30','--json'],capture_output=True,text=True)
        j=json.loads(p.stdout[p.stdout.index('{'):]); res=j.get('result',{})
        if p.returncode!=0 or not res: sys.exit('BULK JOB FAILED: '+str(j.get('message'))[:400])
        print('  ',{k:res.get(k) for k in ('numberRecordsProcessed','numberRecordsFailed','state')})
        if res.get('numberRecordsFailed'): sys.exit('FAILED rows, stop and inspect job '+str(res.get('jobId')))
        time.sleep(30)
bulk('step1_fixed_price',[{'Id':r['Id'],'isFixedPrice__c':'true','FixedPriceUntil__c':'2027-02-01','ApprovalComments__c':comment(r)} for r in R],['Id','isFixedPrice__c','FixedPriceUntil__c','ApprovalComments__c'])
if EXEC:
    ids=[r['Id'] for r in R]; bad=[];st=collections.Counter()
    for i in range(0,len(ids),150):
        q="SELECT Id,Status__c,IsActive__c,isFixedPrice__c,BasePrice__c,From_Discount_1__c,FixedPrice_1__c FROM Product_Discount__c WHERE Id IN (%s)"%','.join(repr(x) for x in ids[i:i+150])
        p=subprocess.run(['sf','data','query','-o','prod','-q',q,'--json'],capture_output=True,text=True)
        for x in json.loads(p.stdout[p.stdout.index('{'):])['result']['records']:
            st[(x['Status__c'],x['IsActive__c'],x['isFixedPrice__c'])]+=1
            d=x['From_Discount_1__c'] or 0; b=x['BasePrice__c']; f=x['FixedPrice_1__c']
            if not x['isFixedPrice__c'] or b is None or f is None or f<=0 or abs(f-round(b*(1-d/100),2))>0.011: bad.append((x['Id'],b,d,f))
    print('state',dict(st)); print('VERIFY mismatches',len(bad)); [print('  ',b) for b in bad[:30]]
else:
    print('dry run only: CSVs written, nothing sent. Run with --execute after the go.')
