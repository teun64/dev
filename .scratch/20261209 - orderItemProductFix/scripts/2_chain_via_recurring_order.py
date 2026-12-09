import json,subprocess,csv,collections
exec(open('build.py').read().split("h=json.load")[0])
d=json.load(open('data.json'));chg=d['chg']
cps=[]
for c in chunks(list(chg)):
    cps+=q("SELECT Id,Name,Subscription25__Contract__r.ContractNumber,Subscription25__Status__c,Subscription25__Product__c,Subscription25__Product__r.Name,Subscription25__Recurring_Order__c,Subscription25__Recurring_Order__r.Name FROM Subscription25__Contract_Product__c WHERE Id IN (%s)"%inl(c))
ros=sorted({c['Subscription25__Recurring_Order__c'] for c in cps if c['Subscription25__Recurring_Order__c']})
rops=collections.defaultdict(list)
for c in chunks(ros):
    for r in q("SELECT Id,Name,Subscription25__Recurring_Order__c,Subscription25__Product__c FROM Subscription25__Recurring_Order_Product__c WHERE Subscription25__Recurring_Order__c IN (%s)"%inl(c)): rops[r['Subscription25__Recurring_Order__c']].append(r)
ois=collections.defaultdict(list)
for c in chunks(ros,100):
    for o in q("SELECT Id,Order.OrderNumber,Order.EffectiveDate,Order.Subscription25__Recurring_Order__c,Product2Id,Product2.Name,Subscription25__Recurring_Order_Product__c FROM OrderItem WHERE Order.Subscription25__Recurring_Order__c IN (%s)"%inl(c)): ois[o['Order']['Subscription25__Recurring_Order__c']].append(o)
json.dump({'cps':cps,'rops':rops,'ois':ois},open('data2.json','w'))
rows=[];st=collections.Counter()
for c in cps:
    h=chg[c['Id']];ro=c['Subscription25__Recurring_Order__c']
    base=dict(Contract=c['Subscription25__Contract__r']['ContractNumber'],ContractProduct=c['Name'],CPId=c['Id'],CPStatus=c['Subscription25__Status__c'],RecurringOrder=c['Subscription25__Recurring_Order__r']['Name'] if ro else '',OldProduct=h['oldN'],TargetProduct=c['Subscription25__Product__r']['Name'],TargetProductId=c['Subscription25__Product__c'])
    if not ro: s='CP has no recurring order'; rows.append({**base,'Result':s});st[s]+=1;continue
    items=sorted(ois[ro],key=lambda o:o['Order']['EffectiveDate'],reverse=True)
    if not items: s='no orders on recurring order'; rows.append({**base,'Result':s});st[s]+=1;continue
    newest=items[0]['Order']['EffectiveDate']
    top=[o for o in items if o['Order']['EffectiveDate']==newest]
    tgt=[r for r in rops[ro] if r['Subscription25__Product__c']==c['Subscription25__Product__c']]
    it=[o for o in top if o['Product2Id']==h['oldId']] or top
    o=it[0]
    notes=[]
    if len(top)>1: notes.append('%d items on newest order'%len(top))
    if len(tgt)!=1: notes.append('%d ROP matching new product (total %d)'%(len(tgt),len(rops[ro])))
    s='change'
    if o['Product2Id']==c['Subscription25__Product__c'] and o['Subscription25__Recurring_Order_Product__c']==(tgt[0]['Id'] if tgt else None): s='already correct'
    st[s]+=1
    rows.append({**base,'Result':s,'Note':'; '.join(notes),'OrderNumber':o['Order']['OrderNumber'],'OrderStart':newest,'OrderItemId':o['Id'],'ItemProductNow':o['Product2']['Name'],'ItemRopNow':o['Subscription25__Recurring_Order_Product__c'] or '','TargetRopId':tgt[0]['Id'] if tgt else '','TargetRopName':tgt[0]['Name'] if tgt else ''})
keys=[];[keys.append(k) for r in rows for k in r if k not in keys]
with open('/Users/teun/Downloads/list1_v2_orderitem_fix_via_recurring_order.csv','w',newline='') as f:
    w=csv.DictWriter(f,fieldnames=keys);w.writeheader();w.writerows(rows)
print(st);print('notes:',collections.Counter(r.get('Note','') for r in rows).most_common(5))
print('item ROP already set:',sum(1 for r in rows if r.get('ItemRopNow')))
