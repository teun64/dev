Savepoint sp = Database.setSavepoint();
Id cid = '8003W000000IF4XQAW';
Map<String,Object> p = new Map<String,Object>{
 'id'=>'75846','platformId'=>1,'accountId'=>'13979','installationId'=>'49135','productId'=>'397',
 'startDate'=>'2017-01-10','quantity'=>1,'unitPrice'=>8.95,'contractTerm'=>12,'renewalTerm'=>12,'noticeTerm'=>0,
 'isBaseService'=>true,'terminationId'=>'3','serviceEndDate'=>'2026-11-10'};
RestRequest rq = new RestRequest(); rq.requestURI='/services/apexrest/UpsertContract'; rq.httpMethod='POST'; rq.requestBody=Blob.valueOf(JSON.serialize(p)); RestContext.request=rq; RestContext.response=new RestResponse();
try {
 Util_Rest.RestResult r = Rest_UpsertContract.handleAction(JSON.serialize(p));
 System.debug('SIM RESULT success=' + r.success + ' msgs=' + String.join(r.messages,' | '));
} catch (Exception e) { System.debug('SIM EXC ' + e.getMessage() + ' ' + e.getStackTraceString()); }
Contract c = [SELECT Status, Termination_Method__c, Subscription25__Termination_Date__c, Service_End_Date__c, Undo_Termination_Allowed__c FROM Contract WHERE Id=:cid];
System.debug('SIM CONTRACT ' + c);
for (Subscription25__Contract_Product__c cp : [SELECT Name, Subscription25__Status__c, Subscription25__Termination_Date__c, Service_End_Date__c, Subscription25__Exclude_From_Corrections__c FROM Subscription25__Contract_Product__c WHERE Subscription25__Contract__c=:cid]) System.debug('SIM CP ' + cp);
for (Order o : [SELECT OrderNumber, Type, Status, EffectiveDate, TotalAmount, CreatedDate FROM Order WHERE Contract__c=:cid ORDER BY CreatedDate DESC]) System.debug('SIM ORDER ' + o);
Database.rollback(sp);
