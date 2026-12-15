// READ-ONLY (GET) prod NL
Subscription25__Administration__c admin = Util_FinancialSystem.getAdministrationForReseller('1');
System.debug('R admin ' + admin.Name + ' cred=' + Util_FinancialSystem.namedCredential(admin, Util_FinancialSystem.CredentialPurpose.READ));
String base = 'api/v1/' + admin.Subscription25__Twinfield_Company_Code__c + '/activities';
for (String es : new List<String>{'CommunicationNotes','Events','Tasks'}) {
  try {
    String r = Util_FinancialSystem.doRequest(admin, Util_FinancialSystem.CredentialPurpose.READ, base + '/' + es, new Map<String,String>{'$top'=>'1'}, 'GET', null, null);
    System.debug('R ' + es + ' ' + (r == null ? 'null' : r.left(2500)));
  } catch (Exception e) { System.debug('R ' + es + ' ERR ' + e.getMessage().left(200)); }
}
