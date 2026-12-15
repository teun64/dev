Subscription25__Administration__c admin = Util_FinancialSystem.getAdministrationForReseller('1');
String div = admin.Subscription25__Twinfield_Company_Code__c;
for (String ep : new List<String>{'api/v1/' + div + '/$metadata', 'api/v1/' + div + '/', 'api/v1/' + div + '/crm', 'api/v1/' + div + '/read/crm/Events','api/v1/' + div + '/sync/CRM/Events','api/v1/' + div + '/crm/Journal','api/v1/' + div + '/feed/Notes'}) {
  try {
    String r = Util_FinancialSystem.doRequest(admin, Util_FinancialSystem.CredentialPurpose.READ, ep, null, 'GET', null, null);
    System.debug('EP ' + ep + ' OK len=' + (r == null ? 0 : r.length()) + ' ' + (r == null ? '' : r.left(800)));
  } catch (Exception e) { System.debug('EP ' + ep + ' ERR ' + e.getMessage().left(160)); }
}
