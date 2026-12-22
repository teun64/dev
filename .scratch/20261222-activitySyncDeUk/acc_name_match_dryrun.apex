// acc, dry run only (nothing written): creator matched by name when the financial id is unknown
Account a = [SELECT Id, FinancialIdAccount__c FROM Account WHERE FinancialIdAccount__c != null LIMIT 1];
Subscription25__Administration__c admin = [SELECT Id, Name, Reseller__c, Subscription25__Twinfield_Company_Code__c FROM Subscription25__Administration__c WHERE Reseller__c = '6' LIMIT 1];
Map<String,Object> row = new Map<String,Object>{ 'ID' => 'abcdefab-0000-4000-8000-000000000001', 'Subject' => 'dry run', 'Notes' => 'x', 'Account' => a.FinancialIdAccount__c,
  'AccountName' => 'x', 'Creator' => 'e21c235f-8f31-4ff0-a8a3-81eab7b25aab', 'CreatorFullName' => 'Jessica Hak', 'Created' => '/Date(1789384318617)/' };
Util_FinancialSystemActivity.Result r = Util_FinancialSystemActivity.importRows(admin, new List<Map<String,Object>>{ row }, true);
System.debug('NAMEMATCH ' + r.toString() + ' unmatchedCreators=' + r.unmatchedUsers + ' userExists=' + [SELECT COUNT() FROM User WHERE Name = 'Jessica Hak' AND IsActive = true]);
