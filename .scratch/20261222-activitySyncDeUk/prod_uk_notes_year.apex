// READ ONLY: dry run, UK notes of the last 400 days
Subscription25__Administration__c admin = Util_FinancialSystem.getAdministrationForReseller('6');
Util_FinancialSystemActivity.Result res = Util_FinancialSystemActivity.run(admin, System.now().addDays(-400), true, 40, null, null);
System.debug('UKYEAR ' + res.toString());
System.debug('UKYEAR unmatched accounts=' + res.unmatchedAccounts);
System.debug('UKYEAR unmatched creators=' + res.unmatchedUsers);
