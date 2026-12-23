import json,subprocess,sys
O='dev'; ACC='001bd00000ef5uMAAQ'
def sf(*a):
    p=subprocess.run(['sf']+list(a)+['-o',O,'--json'],capture_output=True,text=True)
    j=json.loads(p.stdout[p.stdout.index('{'):]); return j
def q(s): 
    j=sf('data','query','-q',s); assert j['status']==0,j; return j['result']['records']
def create(vals):
    j=sf('data','create','record','-s','Product_Discount__c','-v',vals); return j['result']['id'] if j['status']==0 else print('CREATE ERR',j.get('message'))
def upd(i,vals):
    j=sf('data','update','record','-s','Product_Discount__c','-i',i,'-v',vals)
    if j['status']!=0: print('UPD ERR',i,vals,j.get('message')[:300])
    return j['status']==0
def show(ids,label):
    print('==',label)
    for r in q("SELECT Id,Product__r.Name,Status__c,IsActive__c,isFixedPrice__c,doApproval__c,Reset_Discount__c,BasePrice__c,From_Discount_1__c,FixedPrice_1__c,ApprovalComments__c FROM Product_Discount__c WHERE Id IN (%s)"%','.join(repr(i) for i in ids)):
        print(' ',r['Product__r']['Name'],'|',r['Status__c'],r['IsActive__c'],'fixed',r['isFixedPrice__c'],'doAppr',r['doApproval__c'],'reset',r['Reset_Discount__c'],'base',r['BasePrice__c'],'d1',r['From_Discount_1__c'],'FP1',r['FixedPrice_1__c'],'|',(r['ApprovalComments__c'] or '')[:50])
