// READ ONLY: DE through the RO credential. Open items sample + dry run of the notes of the last 90 days.
Subscription25__Administration__c admin = Util_FinancialSystem.getAdministrationForReseller('5');
System.debug('DE admin=' + admin.Name + ' division=' + admin.Subscription25__Twinfield_Company_Code__c + ' cred=' + Util_FinancialSystem.namedCredential(admin, Util_FinancialSystem.CredentialPurpose.READ));
// 1. open items: first page of ReceivablesList, grouped by account
String body = Util_FinancialSystem.doRequest(admin, Util_FinancialSystem.CredentialPurpose.READ,
  'api/v1/' + admin.Subscription25__Twinfield_Company_Code__c + '/read/financial/ReceivablesList',
  new Map<String,String>{'$select' => 'AccountId,AccountName,Amount,CurrencyCode,DueDate,InvoiceNumber', '$top' => '60'}, 'GET', null, null);
Object parsed = JSON.deserializeUntyped(body);
List<Object> rows = parsed instanceof List<Object> ? (List<Object>) parsed : (List<Object>) ((Map<String,Object>) parsed).get('results');
Map<String, Decimal> tot = new Map<String, Decimal>(); Map<String,Integer> cnt = new Map<String,Integer>();
for (Object o : rows) { Map<String,Object> r = (Map<String,Object>) o; String g = String.valueOf(r.get('AccountId')).toLowerCase();
  tot.put(g, (tot.containsKey(g) ? tot.get(g) : 0) + Decimal.valueOf(String.valueOf(r.get('Amount')))); cnt.put(g, (cnt.containsKey(g) ? cnt.get(g) : 0) + 1); }
System.debug('DE open items rows on first page=' + rows.size() + ' accounts=' + tot.size());
for (Account a : [SELECT Id, Name, FinancialIdAccount__c, Reseller_Name__c FROM Account WHERE FinancialIdAccount__c IN :tot.keySet() LIMIT 10]) {
  System.debug('DE TESTCUSTOMER ' + a.Name + ' id=' + a.Id + ' reseller=' + a.Reseller_Name__c + ' items=' + cnt.get(a.FinancialIdAccount__c.toLowerCase()) + ' total=' + tot.get(a.FinancialIdAccount__c.toLowerCase()));
}
// 2. notes of the last 90 days: dry run, nothing written
Util_FinancialSystemActivity.Result res = Util_FinancialSystemActivity.run(admin, System.now().addDays(-90), true, 40, null, null);
System.debug('DE NOTES ' + res.toString() + ' now=' + System.now());
System.debug('DE NOTES unmatched accounts=' + res.unmatchedAccounts);
System.debug('DE NOTES unmatched creators=' + res.unmatchedUsers);
