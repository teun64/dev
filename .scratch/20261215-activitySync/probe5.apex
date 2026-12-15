Set<String> seen = new Set<String>();
for (Subscription25__Administration__c a : [SELECT Reseller__c FROM Subscription25__Administration__c]) {
  if (a.Reseller__c == null || !seen.add(a.Reseller__c)) continue;
  Subscription25__Administration__c admin = Util_FinancialSystem.getAdministrationForReseller(a.Reseller__c);
  if (admin == null) continue;
  String base = 'api/v1/' + admin.Subscription25__Twinfield_Company_Code__c + '/activities';
  for (String es : new List<String>{'Events','CommunicationNotes','Tasks'}) {
    try {
      String r = Util_FinancialSystem.doRequest(admin, Util_FinancialSystem.CredentialPurpose.READ, base + '/' + es, new Map<String,String>{'$top'=>'1'}, 'GET', null, null);
      System.debug('R ' + admin.Name + ' ' + es + ' ' + (r == null ? 'null' : r.left(1800)));
    } catch (Exception e) { System.debug('R ' + admin.Name + ' ' + es + ' ERR ' + e.getMessage().left(120)); }
  }
}
