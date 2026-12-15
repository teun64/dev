Subscription25__Administration__c admin = Util_FinancialSystem.getAdministrationForReseller('1');
String div = admin.Subscription25__Twinfield_Company_Code__c;
for (String svc : new List<String>{'documents','workflow','general','project','hrm','read/crm','read/documents','read/workflow','read/project','sync/CRM','sync/Documents','sync/Project','activities','cashflow','logistics','read/general','mailbox','social','read/system'}) {
  try {
    String r = Util_FinancialSystem.doRequest(admin, Util_FinancialSystem.CredentialPurpose.READ, 'api/v1/' + div + '/' + svc, null, 'GET', null, null);
    Object o = JSON.deserializeUntyped(r);
    List<Object> es = (List<Object>)((Map<String,Object>)o).get('EntitySets');
    String hit = '';
    for (Object x : es) { String s = ((String)x).toLowerCase(); if (s.contains('activ') || s.contains('event') || s.contains('note') || s.contains('task') || s.contains('action') || s.contains('timeline') || s.contains('feed') || s.contains('social') || s.contains('journal') || s.contains('call') || s.contains('appoint')) hit += x + ','; }
    System.debug('SVC ' + svc + ' n=' + es.size() + ' HITS=' + hit);
  } catch (Exception e) { System.debug('SVC ' + svc + ' ERR ' + e.getMessage().left(100)); }
}
