Subscription25__Administration__c admin = Util_FinancialSystem.getAdministrationForReseller('1');
String base = 'api/v1/' + admin.Subscription25__Twinfield_Company_Code__c + '/activities';
String flt = 'Created ge datetime\'' + System.now().addDays(-90).formatGmt('yyyy-MM-dd\'T\'HH:mm:ss') + '\'';
for (String es : new List<String>{'CommunicationNotes','Events','Tasks'}) {
  try {
    String r = Util_FinancialSystem.doRequest(admin, Util_FinancialSystem.CredentialPurpose.READ, base + '/' + es + '/$count', new Map<String,String>{'$filter'=>flt}, 'GET', null, null);
    System.debug('R count90 ' + es + ' = ' + r);
    String r2 = Util_FinancialSystem.doRequest(admin, Util_FinancialSystem.CredentialPurpose.READ, base + '/' + es + '/$count', null, 'GET', null, null);
    System.debug('R countAll ' + es + ' = ' + r2);
  } catch (Exception e) { System.debug('R ' + es + ' ERR ' + e.getMessage().left(160)); }
}
Integer f = [SELECT COUNT() FROM User WHERE Exact_ID__c != null];
System.debug('R prodUsers withExactId=' + f + ' total=' + [SELECT COUNT() FROM User]);
for (User u : [SELECT Name, IsActive, Exact_ID__c FROM User WHERE Name IN ('Anneke Keinemans','Anneke van Schenkhof','Bianca Jonkers','Corné van Helten','Jessica Hak')]) System.debug('R user ' + u.Name + ' active=' + u.IsActive + ' ExactId=' + u.Exact_ID__c);
