// PROD dry run: reads Exact (READ credential), writes NOTHING except Event_Log__c. No posts.
Subscription25__Administration__c admin = Util_FinancialSystem.getAdministrationForReseller('1');
System.debug('ADMIN ' + admin.Id + ' ' + admin.Name + ' division=' + admin.Subscription25__Twinfield_Company_Code__c);
Id jobId = Database.executeBatch(new Batch_FinancialSystemActivitySync(System.now().addDays(-90), true, 40, admin.Id, null), 1);
System.debug('JOB ' + jobId);
