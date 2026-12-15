Subscription25__Administration__c admin = Util_FinancialSystem.getAdministrationForReseller('1');
String div = admin.Subscription25__Twinfield_Company_Code__c;
String base = 'api/v1/' + div + '/activities';
System.debug('SETS ' + Util_FinancialSystem.doRequest(admin, Util_FinancialSystem.CredentialPurpose.READ, base, null, 'GET', null, null));
for (String es : new List<String>{'Events','CommunicationNotes','Tasks'}) {
  try {
    String r = Util_FinancialSystem.doRequest(admin, Util_FinancialSystem.CredentialPurpose.READ, base + '/' + es, new Map<String,String>{'$top'=>'1'}, 'GET', null, null);
    System.debug('ES ' + es + ' ' + (r == null ? 'null' : r.left(2500)));
  } catch (Exception e) { System.debug('ES ' + es + ' ERR ' + e.getMessage().left(200)); }
}
