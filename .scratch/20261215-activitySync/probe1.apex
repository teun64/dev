// READ-ONLY probe: GET only, dev
Subscription25__Administration__c admin = Util_FinancialSystem.getAdministrationForReseller('1');
System.debug('ADMIN ' + (admin == null ? 'null' : admin.Name + ' div=' + admin.Subscription25__Twinfield_Company_Code__c + ' cred=' + Util_FinancialSystem.namedCredential(admin, Util_FinancialSystem.CredentialPurpose.READ)));
if (admin != null) {
  String div = admin.Subscription25__Twinfield_Company_Code__c;
  for (String ep : new List<String>{'crm/Events','crm/Tasks','crm/Notes','crm/Activities'}) {
    try {
      String r = Util_FinancialSystem.doRequest(admin, Util_FinancialSystem.CredentialPurpose.READ, 'api/v1/' + div + '/' + ep, new Map<String,String>{'$top'=>'2'}, 'GET', null, null);
      System.debug('EP ' + ep + ' OK ' + (r == null ? 'null' : r.left(1500)));
    } catch (Exception e) { System.debug('EP ' + ep + ' ERR ' + e.getMessage().left(200)); }
  }
}
