import csv,sys
rows=[r for r in csv.DictReader(open('/Users/teun/Downloads/list1_v2_orderitem_fix_via_recurring_order.csv')) if r['Result']=='change']
a,b=int(sys.argv[1]),int(sys.argv[2])
data=";".join("%s,%s,%s"%(r['OrderItemId'],r['TargetProductId'],r['TargetRopId']) for r in rows[a:b])
open('/private/tmp/claude-501/s/862348501618/scratchpad/dry3.apex','w').write("""Savepoint sp = Database.setSavepoint();
Map<Id,Id> prod=new Map<Id,Id>(); Map<Id,Id> rop=new Map<Id,Id>();
for (String s : '%s'.split(';')) { List<String> p=s.split(','); prod.put(p[0],p[1]); rop.put(p[0],p[2]); }
List<String> fl=new List<String>(); Map<String,Schema.SObjectField> fm=Schema.SObjectType.OrderItem.fields.getMap();
for (String f : fm.keySet()) { Schema.DescribeFieldResult d=fm.get(f).getDescribe(); if (d.isCreateable() && f!='product2id' && f!='pricebookentryid') fl.add(f); }
Set<Id> keys=prod.keySet();
Map<Id,OrderItem> old=new Map<Id,OrderItem>((List<OrderItem>)Database.query('SELECT Id, PricebookEntry.Product2Id, Order.Pricebook2Id, Order.CurrencyIsoCode, Order.Status, ' + String.join(fl,',') + ' FROM OrderItem WHERE Id IN :keys'));
Map<Id,OrderItem> od=new Map<Id,OrderItem>([SELECT Id, Product2.Name, UnitPrice, ListPrice, Quantity, TotalPrice, Subscription25__Net_Amount__c, Subscription25__Gross_Amount__c FROM OrderItem WHERE Id IN :keys]);
Set<Id> oids=new Set<Id>(); for (OrderItem o : old.values()) oids.add(o.OrderId);
Map<Id,Order> ob=new Map<Id,Order>([SELECT Id, TotalAmount, Status, (SELECT Id FROM OrderItems) FROM Order WHERE Id IN :oids]);
Map<Id,Decimal> tb=new Map<Id,Decimal>(); Map<Id,Integer> cb=new Map<Id,Integer>(); for (Order o: ob.values()) { tb.put(o.Id,o.TotalAmount); cb.put(o.Id,o.OrderItems.size()); }
Map<String,Id> pbe=new Map<String,Id>(); Map<Id,Decimal> pbp=new Map<Id,Decimal>();
for (PricebookEntry e : [SELECT Id, UnitPrice, Product2Id, Pricebook2Id, CurrencyIsoCode FROM PricebookEntry WHERE Product2Id IN :prod.values() AND IsActive=true]) { pbe.put(e.Product2Id+'|'+e.Pricebook2Id+'|'+e.CurrencyIsoCode, e.Id); pbp.put(e.Id,e.UnitPrice); }
Map<String,Integer> errs=new Map<String,Integer>(); Integer nopbe=0; Integer ins=0; Integer del=0;
List<Order> ords=new List<Order>(); for (Id i : oids) ords.add(new Order(Id=i,Status='Draft'));
for (Database.SaveResult r : Database.update(ords,false)) if (!r.isSuccess()) { String m='ORDER->Draft '+r.getErrors()[0].getMessage(); errs.put(m,(errs.containsKey(m)?errs.get(m):0)+1); }
List<OrderItem> news=new List<OrderItem>(); List<OrderItem> dels=new List<OrderItem>();
for (OrderItem o : old.values()) {
  Id pe=pbe.get(prod.get(o.Id)+'|'+o.Order.Pricebook2Id+'|'+o.Order.CurrencyIsoCode);
  if (pe==null) { nopbe++; continue; }
  OrderItem n=new OrderItem(PricebookEntryId=pe);
  for (String f : fl) { if (f=='orderid') n.OrderId=o.OrderId; else { try { n.put(f,o.get(f)); } catch (Exception e) {} } }
  n.put('Subscription25__Product__c',prod.get(o.Id)); n.put('Subscription25__Recurring_Order_Product__c',rop.get(o.Id));
  n.put('ListPrice',pbp.get(pe)); n.UnitPrice=o.UnitPrice;
  news.add(n); dels.add(o);
}
Database.SaveResult[] insRes=Database.insert(news,false); Map<Id,Id> o2n=new Map<Id,Id>(); for (Integer i=0;i<news.size();i++) if (insRes[i].isSuccess()) o2n.put(dels[i].Id,news[i].Id);
for (Database.SaveResult r : insRes) { if (r.isSuccess()) ins++; else { String m='INSERT '+r.getErrors()[0].getStatusCode()+': '+r.getErrors()[0].getMessage(); errs.put(m,(errs.containsKey(m)?errs.get(m):0)+1);} }
for (Database.DeleteResult r : Database.delete(dels,false)) { if (r.isSuccess()) del++; else { String m='DELETE '+r.getErrors()[0].getStatusCode()+': '+r.getErrors()[0].getMessage(); errs.put(m,(errs.containsKey(m)?errs.get(m):0)+1);} }
for (Order o : ords) o.Status='Activated';
for (Database.SaveResult r : Database.update(ords,false)) if (!r.isSuccess()) { String m='ORDER->Activated '+r.getErrors()[0].getMessage(); errs.put(m,(errs.containsKey(m)?errs.get(m):0)+1); }
Integer totDiff=0; Integer cntDiff=0; Integer actOk=0;
for (Order o : [SELECT Id, TotalAmount, Status, (SELECT Id, UnitPrice, Subscription25__Product__c, Subscription25__Recurring_Order_Product__c FROM OrderItems) FROM Order WHERE Id IN :oids]) {
  if (o.TotalAmount!=tb.get(o.Id)) { totDiff++; System.debug('DRY TOTAL '+o.Id+' '+tb.get(o.Id)+' -> '+o.TotalAmount); }
  if (o.OrderItems.size()!=cb.get(o.Id)) cntDiff++;
  if (o.Status=='Activated') actOk++;
}
Map<Id,OrderItem> nw=new Map<Id,OrderItem>([SELECT Id, Order.OrderNumber, Product2.Name, UnitPrice, ListPrice, Quantity, TotalPrice, Subscription25__Net_Amount__c, Subscription25__Gross_Amount__c FROM OrderItem WHERE Id IN :o2n.values()]);
for (Id oid : o2n.keySet()) { OrderItem a=od.get(oid); OrderItem b=nw.get(o2n.get(oid)); System.debug('DRYROW;'+oid+';'+b.Order.OrderNumber+';'+a.Product2.Name+';'+b.Product2.Name+';'+a.UnitPrice+';'+b.UnitPrice+';'+a.ListPrice+';'+b.ListPrice+';'+a.Quantity+';'+b.Quantity+';'+a.TotalPrice+';'+b.TotalPrice+';'+a.Subscription25__Net_Amount__c+';'+b.Subscription25__Net_Amount__c+';'+a.Subscription25__Gross_Amount__c+';'+b.Subscription25__Gross_Amount__c); }
System.debug('DRY items='+old.size()+' noPBE='+nopbe+' inserted='+ins+' deleted='+del+' orderTotalChanged='+totDiff+' itemCountChanged='+cntDiff+' ordersActivated='+actOk+'/'+oids.size()+' errors='+errs);
if (!errs.isEmpty() || del!=ins || ins!=old.size()) { Database.rollback(sp); System.debug('DRY ROLLEDBACK'); } else { System.debug('DRY COMMITTED'); }
"""%data)
