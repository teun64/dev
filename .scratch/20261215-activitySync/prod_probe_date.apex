Subscription25__Administration__c admin = Util_FinancialSystem.getAdministrationForReseller('1');
String ep = 'api/v1/' + admin.Subscription25__Twinfield_Company_Code__c + '/activities/CommunicationNotes';
String body = Util_FinancialSystem.doRequest(admin, Util_FinancialSystem.CredentialPurpose.READ, ep,
  new Map<String,String>{'$select' => 'ID,Created,Subject,Date', '$filter' => 'Created ge datetime\'2026-10-20T00:00:00\' and Created le datetime\'2026-10-21T00:00:00\'', '$top' => '20'}, 'GET', null, 'probe');
List<Object> raw = (List<Object>) JSON.deserializeUntyped(body);
for (Object o : raw) { Map<String,Object> r = (Map<String,Object>) o; System.debug('PROBE ' + r.get('Created') + ' | Date=' + r.get('Date') + ' | ' + r.get('Subject')); }
System.debug('PROBE n=' + raw.size());
