// READ ONLY: raw ReceivablesList rows vs the open items card for one UK account
Account a = [SELECT Id, Name, FinancialIdAccount__c FROM Account WHERE Id = '001AO000002c4a2YAA'];
Subscription25__Administration__c admin = Util_FinancialSystem.getAdministrationForReseller('6');
String body = Util_FinancialSystem.doRequest(admin, Util_FinancialSystem.CredentialPurpose.READ,
  'api/v1/' + admin.Subscription25__Twinfield_Company_Code__c + '/read/financial/ReceivablesList',
  new Map<String,String>{'$filter' => 'AccountId eq guid\'' + a.FinancialIdAccount__c + '\''}, 'GET', null, null);
System.debug('RITA RAW ' + body.replaceAll('\\s+',' ').left(1500));
Util_FinancialSystemReceivables.OpenItems o = Util_FinancialSystemReceivables.getOpenItems(a.Id);
System.debug('RITA CARD ' + JSON.serialize(o).left(800));
