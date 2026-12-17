// PROD read-only probe 2: any notes at all with a Contact GUID in the last 90 days?
Subscription25__Administration__c admin = Util_FinancialSystem.getAdministrationForReseller('1');
String ep = 'api/v1/' + admin.Subscription25__Twinfield_Company_Code__c + '/activities/CommunicationNotes';
Datetime since = System.now().addDays(-90);
String body = Util_FinancialSystem.doRequest(admin, Util_FinancialSystem.CredentialPurpose.READ, ep,
    new Map<String,String>{'$select' => 'ID,Created,Contact,ContactFullName,Account', '$filter' => 'Created ge datetime\'' + since.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss') + '\' and Contact ne null', '$top' => '60'}, 'GET', null, 'probe2');
Object parsed = JSON.deserializeUntyped(body);
List<Object> raw = parsed instanceof List<Object> ? (List<Object>) parsed : (List<Object>) ((Map<String,Object>) parsed).get('results');
System.debug('PROBE2 notes with Contact (first page)=' + raw.size());
Set<String> guids = new Set<String>();
for (Object o : raw) { Map<String,Object> r = (Map<String,Object>) o; if (r.get('Contact') != null) guids.add(String.valueOf(r.get('Contact')).toLowerCase()); }
System.debug('PROBE2 distinct=' + guids.size() + ' acrMatches=' + [SELECT COUNT() FROM AccountContactRelation WHERE FinancialIdContact__c IN :guids]);
for (Integer i = 0; i < Math.min(3, raw.size()); i++) { Map<String,Object> r = (Map<String,Object>) raw[i]; System.debug('PROBE2 row ' + r.get('Contact') + ' / ' + r.get('ContactFullName')); }
