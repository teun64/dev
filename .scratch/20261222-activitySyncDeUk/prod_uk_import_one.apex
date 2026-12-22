// UK notes of ONE account (John Sheffield), last 400 days, real run
Id adminId = [SELECT Id FROM Subscription25__Administration__c WHERE Reseller__c = '6' LIMIT 1].Id;
Database.executeBatch(new Batch_FinancialSystemActivitySync(System.now().addDays(-400), false, 40, adminId, new Set<String>{ '1f9aa6a2-adca-4a7c-acb5-f320eeeeb89b' }), 1);
