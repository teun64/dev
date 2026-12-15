// READ-ONLY (GET) prod NL: 90-day profile
Subscription25__Administration__c admin = Util_FinancialSystem.getAdministrationForReseller('1');
String base = 'api/v1/' + admin.Subscription25__Twinfield_Company_Code__c + '/activities';
Datetime since = System.now().addDays(-90);
String flt = 'Created ge datetime\'' + since.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss') + '\'';
Map<String,String> exactUsers = new Map<String,String>();
for (User u : [SELECT Exact_ID__c, Name, IsActive FROM User WHERE Exact_ID__c != null]) exactUsers.put(u.Exact_ID__c.toLowerCase(), u.Name + (u.IsActive ? '' : ' (inactive)'));
Map<String,String> sel = new Map<String,String>{
  'CommunicationNotes' => 'ID,Created,Creator,CreatorFullName,Account,Contact,Status',
  'Events' => 'ID,Created,Creator,CreatorFullName,Account,Contact,Status',
  'Tasks' => 'ID,Created,Creator,CreatorFullName,Account,Contact,Status,TaskType,TaskTypeDescription'};
for (String es : sel.keySet()) {
  Integer n = 0, pages = 0, noAcc = 0, hasContact = 0, matched = 0;
  Map<String,Integer> types = new Map<String,Integer>(), status = new Map<String,Integer>(), creators = new Map<String,Integer>();
  Map<String,String> params = new Map<String,String>{'$select' => sel.get(es), '$filter' => flt};
  String endpoint = base + '/' + es; String shape = '';
  try {
    for (Integer p = 0; p < 40; p++) {
      String r = Util_FinancialSystem.doRequest(admin, Util_FinancialSystem.CredentialPurpose.READ, endpoint, params, 'GET', null, null);
      Object o = JSON.deserializeUntyped(r);
      List<Object> rows; String next = null;
      if (o instanceof List<Object>) { rows = (List<Object>) o; shape = 'array'; }
      else { Map<String,Object> m = (Map<String,Object>) o; rows = (List<Object>) m.get('results'); next = (String) m.get('__next'); shape = 'map'; }
      pages++;
      for (Object x : rows) {
        Map<String,Object> a = (Map<String,Object>) x; n++;
        if (a.get('Account') == null) noAcc++;
        if (a.get('Contact') != null) hasContact++;
        String t = es == 'Tasks' ? String.valueOf(a.get('TaskTypeDescription')) : '-'; types.put(t, (types.containsKey(t) ? types.get(t) : 0) + 1);
        String s = String.valueOf(a.get('Status')); status.put(s, (status.containsKey(s) ? status.get(s) : 0) + 1);
        String c = String.valueOf(a.get('CreatorFullName')) + (exactUsers.containsKey(String.valueOf(a.get('Creator')).toLowerCase()) ? ' [SF:' + exactUsers.get(String.valueOf(a.get('Creator')).toLowerCase()) + ']' : ' [NO SF USER]');
        creators.put(c, (creators.containsKey(c) ? creators.get(c) : 0) + 1);
      }
      if (next == null) break;
      endpoint = next.substringAfter('/api/v1/'); endpoint = 'api/v1/' + endpoint; params = null;
      if (next.contains('?')) { endpoint = 'api/v1/' + next.substringAfter('/api/v1/').substringBefore('?'); params = new Map<String,String>(); for (String kv : next.substringAfter('?').split('&')) { List<String> p2 = kv.split('=', 2); params.put(EncodingUtil.urlDecode(p2[0], 'UTF-8'), p2.size() > 1 ? EncodingUtil.urlDecode(p2[1], 'UTF-8') : ''); } }
    }
  } catch (Exception e) { System.debug('R ' + es + ' ERR ' + e.getMessage().left(200)); }
  System.debug('R ' + es + ' shape=' + shape + ' pages=' + pages + ' n=' + n + ' noAccount=' + noAcc + ' withContact=' + hasContact + ' status=' + status + ' taskTypes=' + types);
  System.debug('R ' + es + ' creators=' + creators);
}
