// PROD: re-run of the last 90 days (NL): existing posts get the execution date line once; new notes are imported as usual.
Subscription25__Administration__c admin = Util_FinancialSystem.getAdministrationForReseller('1');
Id jobId = Database.executeBatch(new Batch_FinancialSystemActivitySync(System.now().addDays(-90), false, 40, admin.Id, null), 1);
System.debug('JOB ' + jobId);
