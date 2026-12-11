@IsTest
private class Test_Svc_EmailErrorCase {

	private static Contact makeContact(String last, Datetime errorDate) {
		Account a = new Account(Name = 'Mail error account ' + last);
		insert a;
		Contact c = new Contact(AccountId = a.Id, FirstName = 'Mail', LastName = last, Email = last.toLowerCase() + '@example.com.invalid');
		insert c;
		update new Contact(Id = c.Id, Email_Error_Source__c = 'Invoice', Email_Error_Date__c = errorDate, Email_Error_Address__c = c.Email, Email_Error_Reference__c = 'NL26900001');
		return c;
	}

	private static Case reload(Id id) {
		return [SELECT Id, Status, IsClosed, ContactId, Subject, Classification_Type__c FROM Case WHERE Id = :id];
	}

	@IsTest
	static void test_queueFollowsAccountReseller() {
		Map<String, Id> queues = new Map<String, Id>();
		for (Group g : [SELECT Id, DeveloperName FROM Group WHERE Type = 'Queue' AND DeveloperName IN ('gqCaseInvoicing1', 'gqCaseInvoicing6')]) {
			queues.put(g.DeveloperName, g.Id);
		}
		System.assert(queues.size() == 2, 'queues gqCaseInvoicing1 and gqCaseInvoicing6 are needed in the org');
		Contact uk = makeContact('UkQueue', Datetime.now().addDays(-1));
		update new Account(Id = uk.AccountId, Reseller_Name__c = '6', Payment_Method_Contracts__c = 'C', Payment_Method_Opportunities__c = '30');
		Contact other = makeContact('NoQueue', Datetime.now().addDays(-1));
		update new Account(Id = other.AccountId, Reseller_Name__c = '2', Payment_Method_Contracts__c = 'C', Payment_Method_Opportunities__c = '30');
		Id ukCase = Svc_EmailErrorCase.ensureCase(uk.Id, 'NL26900001', null);
		Id otherCase = Svc_EmailErrorCase.ensureCase(other.Id, 'NL26900001', null);
		System.assertEquals(queues.get('gqCaseInvoicing6'), [SELECT OwnerId FROM Case WHERE Id = :ukCase].OwnerId, 'UK account: UK queue');
		System.assertEquals(queues.get('gqCaseInvoicing1'), [SELECT OwnerId FROM Case WHERE Id = :otherCase].OwnerId, 'no queue for the reseller: NL');
	}

	@IsTest
	static void test_oneOpenCaseIsReusedForTheContact() {
		Contact c = makeContact('Reuse', Datetime.now().addDays(-1));
		Id first = Svc_EmailErrorCase.ensureCase(c.Id, 'NL26900001', 'detail');
		Id second = Svc_EmailErrorCase.ensureCase(c.Id, 'NL26900002', null);
		System.assertNotEquals(null, first);
		System.assertEquals(first, second, 'a second failure of the same contact reuses the open case');
		Case k = reload(first);
		System.assertEquals('Invoicing', k.Classification_Type__c);
		System.assertEquals(c.Id, k.ContactId);
		System.assertEquals(first, [SELECT Email_Error_Followup_Case__c FROM Contact WHERE Id = :c.Id].Email_Error_Followup_Case__c);
		System.assertEquals(1, [SELECT COUNT() FROM Case WHERE ContactId = :c.Id]);
	}

	@IsTest
	static void test_subjectAddsContactNameOnlyWhenItDiffersFromTheAccount() {
		Contact c = makeContact('Subject', Datetime.now().addDays(-1));
		Id k = Svc_EmailErrorCase.ensureCase(c.Id, 'NL26900001', null);
		String s = reload(k).Subject;
		System.assert(s.startsWith('Email error Invoice: subject@example.com.invalid (Mail error account Subject - Mail Subject)'), s);
		Contact same = [SELECT Id, Name, Email, Email_Error_Source__c, Account.Name FROM Contact WHERE Id = :c.Id];
		update new Account(Id = [SELECT AccountId FROM Contact WHERE Id = :c.Id].AccountId, Name = 'Mail Subject');
		same = [SELECT Id, Name, Email, Email_Error_Source__c, Account.Name FROM Contact WHERE Id = :c.Id];
		System.assertEquals('Email error Invoice: subject@example.com.invalid (Mail Subject)', Svc_EmailErrorCase.subject(same));
	}

	@IsTest
	static void test_closedCaseIsReopenedWhenTheSameAddressFailsAgain() {
		Contact c = makeContact('Reopen', Datetime.now().addDays(-1));
		Id first = Svc_EmailErrorCase.ensureCase(c.Id, 'NL26900001', null);
		update new Case(Id = first, Status = 'Closed');
		System.assertEquals(first, Svc_EmailErrorCase.ensureCase(c.Id, 'NL26900001', null));
		System.assertEquals('Reopened', reload(first).Status);
		System.assertEquals(1, [SELECT COUNT() FROM Case WHERE ContactId = :c.Id]);
	}

	@IsTest
	static void test_newErrorAfterTheCloseOpensANewCase() {
		Contact c = makeContact('Newer', Datetime.now().addDays(-1));
		Id first = Svc_EmailErrorCase.ensureCase(c.Id, 'NL26900001', null);
		update new Case(Id = first, Status = 'Closed');
		update new Contact(Id = c.Id, Email_Error_Date__c = Datetime.now().addHours(1));
		Id second = Svc_EmailErrorCase.ensureCase(c.Id, 'NL26900001', null);
		System.assertNotEquals(first, second, 'an error newer than the close = another address / new failure');
		System.assertEquals(2, [SELECT COUNT() FROM Case WHERE ContactId = :c.Id]);
	}

	@IsTest
	static void test_noErrorNoCase() {
		Account a = new Account(Name = 'No error account');
		insert a;
		Contact c = new Contact(AccountId = a.Id, LastName = 'Clean', Email = 'clean@example.com.invalid');
		insert c;
		System.assertEquals(null, Svc_EmailErrorCase.ensureCase(c.Id, null, null));
	}

	@IsTest
	static void test_closeForClosesTheOpenCase() {
		Contact c = makeContact('Closing', Datetime.now().addDays(-1));
		Id k = Svc_EmailErrorCase.ensureCase(c.Id, 'NL26900001', null);
		Svc_EmailErrorCase.closeFor(new Set<Id>{ c.Id });
		System.assertEquals(true, reload(k).IsClosed);
	}

	@IsTest
	static void test_ownErrorsAreRecognised() {
		System.assertEquals(true, Svc_EmailErrorCase.isOwnError('Invalid entity type for whatId'));
		System.assertEquals(true, Svc_EmailErrorCase.isOwnError('Email limit exceeded.'));
		System.assertEquals(false, Svc_EmailErrorCase.isOwnError('The target object email address is currently marked as bounced.'));
		System.assertEquals(false, Svc_EmailErrorCase.isOwnError(null));
	}

	@IsTest
	static void test_invoiceFailureStampsTheContactAndLinksTheInvoice() {
		Subscription25__Administration__c adm = Test_Data.createAdministration(true);
		Account a = Test_Data.createAccount('Invoice mail error BV', '9072', 'B2B', true);
		Contact c = new Contact(AccountId = a.Id, LastName = 'Invoiced', Email = 'invoiced@example.com.invalid');
		insert c;
		Subscription25__Invoice__c inv = Test_Data.createInvoice(adm.Id, a.Id, 'DRAFT', false);
		inv.Subscription25__Contact_Person__c = c.Id;
		inv.Subscription25__Email_Status__c = 'ERROR';
		inv.Subscription25__Email_Error_Message__c = 'The target object email address is currently marked as bounced.';
		Database.insert(inv, AccessLevel.SYSTEM_MODE);
		Svc_EmailErrorCase.Request req = new Svc_EmailErrorCase.Request();
		req.invoiceId = inv.Id;
		List<Svc_EmailErrorCase.Result> res = Svc_EmailErrorCase.invoiceFailed(new List<Svc_EmailErrorCase.Request>{ req });
		System.assertNotEquals(null, res[0].caseId);
		Contact r = [SELECT Email_Error_Source__c, Email_Error_Followup_Case__c FROM Contact WHERE Id = :c.Id];
		System.assertEquals('Invoice', r.Email_Error_Source__c);
		System.assertEquals(res[0].caseId, r.Email_Error_Followup_Case__c);
		System.assertEquals(res[0].caseId, [SELECT Email_Failure_Case__c FROM Subscription25__Invoice__c WHERE Id = :inv.Id].Email_Failure_Case__c);
		// own error: no case
		Util_FinancialSystem_Invoice.saveInvoices(new List<Subscription25__Invoice__c>{ new Subscription25__Invoice__c(Id = inv.Id, Subscription25__Email_Error_Message__c = 'Invalid entity type for whatId') });
		Svc_EmailErrorCase.Request req2 = new Svc_EmailErrorCase.Request();
		req2.invoiceId = inv.Id;
		System.assertEquals(null, Svc_EmailErrorCase.invoiceFailed(new List<Svc_EmailErrorCase.Request>{ req2 })[0].caseId);
	}

	@IsTest
	static void test_invoiceWithoutAddressGetsOneCasePerAccount() {
		Subscription25__Administration__c adm = Test_Data.createAdministration(true);
		Account a = Test_Data.createAccount('No address BV', '9073', 'B2B', true);
		Subscription25__Invoice__c i1 = Test_Data.createInvoice(adm.Id, a.Id, 'DRAFT', false);
		Subscription25__Invoice__c i2 = Test_Data.createInvoice(adm.Id, a.Id, 'DRAFT', false);
		i1.Subscription25__Email_Status__c = 'WILL_NOT_BE_SENT';
		i2.Subscription25__Email_Status__c = 'WILL_NOT_BE_SENT';
		Database.insert(new List<Subscription25__Invoice__c>{ i1, i2 }, AccessLevel.SYSTEM_MODE);
		Svc_EmailErrorCase.Request r1 = new Svc_EmailErrorCase.Request();
		r1.invoiceId = i1.Id;
		Svc_EmailErrorCase.Request r2 = new Svc_EmailErrorCase.Request();
		r2.invoiceId = i2.Id;
		List<Svc_EmailErrorCase.Result> res = Svc_EmailErrorCase.invoiceFailed(new List<Svc_EmailErrorCase.Request>{ r1, r2 });
		System.assertNotEquals(null, res[0].caseId);
		System.assertEquals(res[0].caseId, res[1].caseId, 'one case for the account');
	}
}
