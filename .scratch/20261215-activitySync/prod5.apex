Subscription25__Administration__c admin = Util_FinancialSystem.getAdministrationForReseller('1');
String base = 'api/v1/' + admin.Subscription25__Twinfield_Company_Code__c + '/activities';
String flt = 'Created ge datetime\'' + System.now().addDays(-90).formatGmt('yyyy-MM-dd\'T\'HH:mm:ss') + '\'';
Map<String,String> found = new Map<String,String>();
String endpoint = base + '/CommunicationNotes'; Map<String,String> params = new Map<String,String>{'$select'=>'Creator,CreatorFullName','$filter'=>flt};
for (Integer p = 0; p < 45 && found.size() < 5; p++) {
  Map<String,Object> m = (Map<String,Object>) JSON.deserializeUntyped(Util_FinancialSystem.doRequest(admin, Util_FinancialSystem.CredentialPurpose.READ, endpoint, params, 'GET', null, null));
  for (Object x : (List<Object>) m.get('results')) { Map<String,Object> a = (Map<String,Object>) x; found.put((String) a.get('CreatorFullName'), (String) a.get('Creator')); }
  String next = (String) m.get('__next'); if (next == null) break;
  endpoint = 'api/v1/' + next.substringAfter('/api/v1/').substringBefore('?'); params = new Map<String,String>();
  for (String kv : next.substringAfter('?').split('&')) { List<String> p2 = kv.split('=', 2); params.put(EncodingUtil.urlDecode(p2[0], 'UTF-8'), p2.size() > 1 ? EncodingUtil.urlDecode(p2[1], 'UTF-8') : ''); }
}
for (String k : found.keySet()) System.debug('R ' + k + ' = ' + found.get(k));
