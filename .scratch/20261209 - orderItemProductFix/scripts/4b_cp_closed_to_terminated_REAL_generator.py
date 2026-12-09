import csv,sys
rows=list(csv.DictReader(open('/Users/teun/Downloads/list2_other_contractproducts_to_terminate.csv')))
a,b=int(sys.argv[1]),int(sys.argv[2])
ids=",".join(r['CPId'] for r in rows[a:b])
open('/private/tmp/claude-501/s/862348501618/scratchpad/dry5.apex','w').write("""Savepoint sp = Database.setSavepoint();
Set<Id> ids=new Set<Id>(); for (String s : '%s'.split(',')) ids.add(s);
Map<Id,Subscription25__Contract_Product__c> bf=new Map<Id,Subscription25__Contract_Product__c>([SELECT Id, Subscription25__Status__c, Subscription25__Termination_Date__c, Service_End_Date__c, Subscription25__Contract__c, Subscription25__Contract__r.Status, Subscription25__Contract__r.Subscription25__Termination_Date__c FROM Subscription25__Contract_Product__c WHERE Id IN :ids]);
Set<Id> cons=new Set<Id>(); for (Subscription25__Contract_Product__c c : bf.values()) cons.add(c.Subscription25__Contract__c);
Integer ordBefore=[SELECT COUNT() FROM Order WHERE Contract__c IN :cons];
List<Subscription25__Contract_Product__c> upd=new List<Subscription25__Contract_Product__c>();
for (Id i : ids) upd.add(new Subscription25__Contract_Product__c(Id=i, Subscription25__Status__c='Terminated'));
Map<String,Integer> errs=new Map<String,Integer>(); Integer ok=0;
for (Database.SaveResult r : Database.update(upd,false)) { if (r.isSuccess()) ok++; else { String m=r.getErrors()[0].getStatusCode()+': '+r.getErrors()[0].getMessage(); errs.put(m,(errs.containsKey(m)?errs.get(m):0)+1);} }
Integer term=0; Integer dateKept=0; Integer sedKept=0; Integer conChg=0; Integer conTdChg=0;
for (Subscription25__Contract_Product__c a : [SELECT Id, Subscription25__Status__c, Subscription25__Termination_Date__c, Service_End_Date__c, Subscription25__Contract__r.Status, Subscription25__Contract__r.Subscription25__Termination_Date__c FROM Subscription25__Contract_Product__c WHERE Id IN :ids]) {
  Subscription25__Contract_Product__c b=bf.get(a.Id);
  if (a.Subscription25__Status__c=='Terminated') term++; else System.debug('DRY NOTTERM '+a.Id+' '+a.Subscription25__Status__c);
  if (a.Subscription25__Termination_Date__c==b.Subscription25__Termination_Date__c) dateKept++; else System.debug('DRY DATE '+a.Id+' '+b.Subscription25__Termination_Date__c+' -> '+a.Subscription25__Termination_Date__c);
  if (a.Service_End_Date__c==b.Service_End_Date__c) sedKept++;
  if (a.Subscription25__Contract__r.Status!=b.Subscription25__Contract__r.Status) conChg++;
  if (a.Subscription25__Contract__r.Subscription25__Termination_Date__c!=b.Subscription25__Contract__r.Subscription25__Termination_Date__c) conTdChg++;
}
Integer ordAfter=[SELECT COUNT() FROM Order WHERE Contract__c IN :cons];
System.debug('DRY cps='+ids.size()+' updOk='+ok+' nowTerminated='+term+' termDateKept='+dateKept+' serviceEndKept='+sedKept+' contractStatusChanged='+conChg+' contractTermDateChanged='+conTdChg+' ordersBefore='+ordBefore+' after='+ordAfter+' errors='+errs);
if (!errs.isEmpty() || ok!=ids.size() || term!=ids.size() || dateKept!=ids.size() || conChg>0 || ordBefore!=ordAfter) { Database.rollback(sp); System.debug('DRY ROLLEDBACK'); } else { System.debug('DRY COMMITTED'); }
"""%ids)
