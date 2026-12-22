// UK notes of the last 400 days, real run (chains itself while there is more)
Id adminId = [SELECT Id FROM Subscription25__Administration__c WHERE Reseller__c = '6' LIMIT 1].Id;
Database.executeBatch(new Batch_FinancialSystemActivitySync(System.now().addDays(-400), false, 40, adminId, null), 1);
