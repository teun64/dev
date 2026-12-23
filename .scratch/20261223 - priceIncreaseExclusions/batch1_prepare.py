# Batch 1 (prepare only): snapshot of the 790 existing discounts + checks. No writes.
import csv,json,subprocess,collections,datetime
def sf(q):
    p=subprocess.run(['sf','data','query','-o','prod','-q',q,'--json'],capture_output=True,text=True)
    j=json.loads(p.stdout[p.stdout.index('{'):]); assert j['status']==0,j.get('message'); return j['result']['records']
ids=[r['Id'] for r in csv.DictReader(open('2_product_discounts.csv')) if r['IsFixedPrice']=='False']
F="Id,Name,OwnerId,Owner.Name,Account__c,Account__r.Name,Account__r.Reseller_Name__c,Product__c,Product__r.Name,Product__r.ProductCode,CurrencyIsoCode,IsActive__c,Status__c,isFixedPrice__c,Reset_Discount__c,doApproval__c,BasePrice__c,From_Quantity_1__c,From_Discount_1__c,From_Quantity_2__c,From_Discount_2__c,From_Quantity_3__c,From_Discount_3__c,From_Quantity_4__c,From_Discount_4__c,FixedPrice_1__c,FixedPrice_2__c,FixedPrice_3__c,FixedPrice_4__c,ApprovalComments__c,ApprovalSales__c,ApprovalFinance__c,ApprovalSubmitter__c,Compound_Key__c"
rec=[]
for i in range(0,len(ids),150):
    rec+=sf(f"SELECT {F} FROM Product_Discount__c WHERE Id IN ({','.join(repr(x) for x in ids[i:i+150])})")
print('records',len(rec))
fn=f"batch1_snapshot_before_{datetime.datetime.now():%Y%m%d_%H%M}.csv"
flat=lambda r,k: r[k.split('.')[0]][k.split('.')[1]] if '.' in k and r.get(k.split('.')[0]) else r.get(k)
cols=[c for c in F.split(',')]
with open(fn,'w',newline='') as f:
    w=csv.writer(f); w.writerow(cols)
    for r in rec: w.writerow([flat(r,c) for c in cols])
print('snapshot',fn)
C=collections.Counter
print('status',C((r['Status__c'],r['IsActive__c']) for r in rec))
print('isFixed',C(r['isFixedPrice__c'] for r in rec),'reset',C(r['Reset_Discount__c'] for r in rec),'doApproval',C(r['doApproval__c'] for r in rec))
print('BasePrice set',sum(r['BasePrice__c'] is not None for r in rec))
print('tier1 qty blank',sum(r['From_Quantity_1__c'] is None for r in rec),'disc1 blank',sum(r['From_Discount_1__c'] is None for r in rec))
print('tiers used',C(sum(r[f'From_Quantity_{n}__c'] is not None for n in (1,2,3,4)) for r in rec))
print('existing FixedPrice_1 set',sum(r['FixedPrice_1__c'] is not None for r in rec))
print('reseller',C(r['Account__r']['Reseller_Name__c'] for r in rec))
print('currency',C(r['CurrencyIsoCode'] for r in rec))
print('owners',C(r['Owner']['Name'] for r in rec).most_common(5))
print('comments set',sum(bool(r['ApprovalComments__c']) for r in rec))
print('discount nonzero tier1',sum(bool(r['From_Discount_1__c']) for r in rec),'|d|<=1 nonzero',sum(1 for r in rec for n in (1,2,3,4) if r[f'From_Discount_{n}__c'] not in (None,0) and abs(r[f'From_Discount_{n}__c'])<=1))
