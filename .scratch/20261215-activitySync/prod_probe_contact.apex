// PROD read-only probe: do notes carry a Contact GUID, and does an ACR exist for it?
Subscription25__Administration__c admin = Util_FinancialSystem.getAdministrationForReseller('1');
String ep = 'api/v1/' + admin.Subscription25__Twinfield_Company_Code__c + '/activities/CommunicationNotes';
String body = Util_FinancialSystem.doRequest(admin, Util_FinancialSystem.CredentialPurpose.READ, ep,
    new Map<String,String>{'$select' => 'ID,Created,Contact,ContactFullName,Account,Creator', '$orderby' => 'Created desc', '$top' => '60'}, 'GET', null, 'probe');
Object parsed = JSON.deserializeUntyped(body);
List<Object> raw = parsed instanceof List<Object> ? (List<Object>) parsed : (List<Object>) ((Map<String,Object>) parsed).get('results');
Integer withGuid = 0; Set<String> guids = new Set<String>();
for (Object o : raw) { Map<String,Object> r = (Map<String,Object>) o; if (r.get('Contact') != null) { withGuid++; guids.add(String.valueOf(r.get('Contact')).toLowerCase()); } }
System.debug('PROBE rows=' + raw.size() + ' withContactGuid=' + withGuid + ' distinct=' + guids.size());
Integer acrHit = [SELECT COUNT() FROM AccountContactRelation WHERE FinancialIdContact__c IN :guids];
System.debug('PROBE acrMatches=' + acrHit);
System.debug('PROBE totalAcrWithGuid=' + [SELECT COUNT() FROM AccountContactRelation WHERE FinancialIdContact__c != null]);
Map<String,Object> first = (Map<String,Object>) raw[0];
System.debug('PROBE newest Created raw=' + first.get('Created') + ' parsed=' + Datetime.newInstance(Long.valueOf(String.valueOf(first.get('Created')).substringBetween('/Date(', ')/').substringBefore('+'))).formatGmt('yyyy-MM-dd HH:mm:ss') + ' nowGMT=' + System.now().formatGmt('yyyy-MM-dd HH:mm:ss'));
for (Integer i = 0; i < Math.min(3, raw.size()); i++) { Map<String,Object> r = (Map<String,Object>) raw[i]; System.debug('PROBE row ' + r.get('Contact') + ' / ' + r.get('ContactFullName')); }
