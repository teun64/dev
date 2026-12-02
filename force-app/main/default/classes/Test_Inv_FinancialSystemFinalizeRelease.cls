@IsTest
private class Test_Inv_FinancialSystemFinalizeRelease {
	@IsTest
	static void release_clearsBackoffOnlyOnStuckInvoices() {
		Subscription25__Administration__c admin = Test_Data.createAdministration(true);
		Account acc = Test_Data.createAccount('Release BV', '9072', 'B2B', true);
		Subscription25__Invoice__c stuck = Test_Data.createInvoice(admin.Id, acc.Id, 'DRAFT', false);
		stuck.Subscription25__Exact_Order_Number__c = '123';
		Subscription25__Invoice__c fine = Test_Data.createInvoice(admin.Id, acc.Id, 'DRAFT', false);
		fine.Subscription25__Exact_Order_Number__c = '124';
		Database.insert(new List<Subscription25__Invoice__c>{ stuck, fine }, AccessLevel.SYSTEM_MODE);
		Util_FinancialSystem_Invoice.saveInvoices(new List<Subscription25__Invoice__c>{
			new Subscription25__Invoice__c(Id = stuck.Id, Subscription25__Sync_State__c = 'COMPLETE', FinSysFinalizeAttempts__c = 5, FinSysFinalizeNextAttempt__c = System.now().addDays(2)),
			new Subscription25__Invoice__c(Id = fine.Id, Subscription25__Sync_State__c = 'COMPLETE')
		});

		Test.startTest();
		Inv_FinancialSystemFinalizeRelease.Request req = new Inv_FinancialSystemFinalizeRelease.Request();
		req.invoiceId = stuck.Id;
		Inv_FinancialSystemFinalizeRelease.Request reqFine = new Inv_FinancialSystemFinalizeRelease.Request();
		reqFine.invoiceId = fine.Id;
		List<Inv_FinancialSystemFinalizeRelease.Response> res = Inv_FinancialSystemFinalizeRelease.releaseInvoices(
			new List<Inv_FinancialSystemFinalizeRelease.Request>{ req, reqFine });
		Test.stopTest();

		System.assertEquals(true, res[0].success);
		System.assertEquals(false, res[1].success, 'Not stuck: nothing to release');
		Subscription25__Invoice__c after = [SELECT FinSysFinalizeAttempts__c, FinSysFinalizeNextAttempt__c FROM Subscription25__Invoice__c WHERE Id = :stuck.Id WITH SYSTEM_MODE];
		System.assertEquals(0, after.FinSysFinalizeAttempts__c);
		System.assertEquals(null, after.FinSysFinalizeNextAttempt__c);
	}

	@IsTest
	static void listController_countsAndReleases() {
		Subscription25__Administration__c admin = Test_Data.createAdministration(true);
		Account acc = Test_Data.createAccount('Release BV 2', '9073', 'B2B', true);
		Subscription25__Invoice__c inv = Test_Data.createInvoice(admin.Id, acc.Id, 'DRAFT', false);
		inv.Subscription25__Exact_Order_Number__c = '125';
		Database.insert(inv, AccessLevel.SYSTEM_MODE);
		Util_FinancialSystem_Invoice.saveInvoices(new List<Subscription25__Invoice__c>{
			new Subscription25__Invoice__c(Id = inv.Id, Subscription25__Sync_State__c = 'COMPLETE', FinSysFinalizeAttempts__c = 3)
		});

		ApexPages.StandardSetController sc = new ApexPages.StandardSetController([SELECT Id FROM Subscription25__Invoice__c WHERE Id = :inv.Id WITH SYSTEM_MODE]);
		sc.setSelected([SELECT Id FROM Subscription25__Invoice__c WHERE Id = :inv.Id WITH SYSTEM_MODE]);
		Ctrl_InvoiceFinalizeRelease ctrl = new Ctrl_InvoiceFinalizeRelease(sc);
		System.assertEquals(1, ctrl.selectedCount);
		System.assertEquals(1, ctrl.stuckCount);
		ctrl.release();
		System.assertEquals(0, ctrl.stuckCount);
		System.assertNotEquals(null, ctrl.back());
		System.assertEquals(0, [SELECT FinSysFinalizeAttempts__c FROM Subscription25__Invoice__c WHERE Id = :inv.Id WITH SYSTEM_MODE].FinSysFinalizeAttempts__c);
	}
}
