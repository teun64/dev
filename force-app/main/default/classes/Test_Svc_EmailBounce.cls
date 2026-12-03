@IsTest
private class Test_Svc_EmailBounce {

	@TestSetup
	static void setup() {
		insert new Subscription25__Schedulable_Class__c(Name = 'Batch_EmailBounceSync', Subscription25__Unique_Name__c = 'Batch_EmailBounceSync');
	}

	private static Contact makeContact(String email) {
		Contact c = new Contact(FirstName = 'Mail', LastName = 'Bounce', Email = email);
		insert c;
		return c;
	}

	private static EmailMessage makeMessage(Id relatedToId, String toAddress) {
		EmailMessage m = new EmailMessage(RelatedToId = relatedToId, ToAddress = toAddress, Subject = 'Test', TextBody = 'Test', Status = '3', Incoming = false);
		insert m;
		return m;
	}

	// the trigger only flags the mail; the batch does the stamping
	private static void bounce(Id messageId) {
		update new EmailMessage(Id = messageId, IsBounced = true);
		System.assertEquals(true, [SELECT Email_Error_Pending__c FROM EmailMessage WHERE Id = :messageId].Email_Error_Pending__c, 'flagged by the trigger');
	}

	private static void runBatch() {
		Test.startTest();
		Database.executeBatch(new Batch_EmailBounceSync(), 50);
		Test.stopTest();
	}

	private static Contact reload(Id id) {
		return [SELECT Id, Email, Email_Error_Source__c, Email_Error_Date__c, Email_Error_Address__c, Email_Error_Reference__c, Email_Error_Case__c, Email_Error_Invoice__c FROM Contact WHERE Id = :id];
	}

	@IsTest
	static void test_bouncedServiceMailStampsTheContactWithTheCase() {
		Contact c = makeContact('service.bounce@example.com');
		Case k = new Case(Subject = 'Bounce test', ContactId = c.Id);
		insert k;
		EmailMessage m = makeMessage(k.Id, 'service.bounce@example.com');
		bounce(m.Id);
		System.assertEquals(null, reload(c.Id).Email_Error_Source__c, 'not stamped before the batch');
		runBatch();
		Contact r = reload(c.Id);
		System.assertEquals(false, [SELECT Email_Error_Pending__c FROM EmailMessage WHERE Id = :m.Id].Email_Error_Pending__c, 'flag released');
		System.assertEquals('Service', r.Email_Error_Source__c);
		System.assertEquals('service.bounce@example.com', r.Email_Error_Address__c);
		System.assertNotEquals(null, r.Email_Error_Date__c);
		System.assertEquals(k.Id, r.Email_Error_Case__c);
		System.assertEquals([SELECT CaseNumber FROM Case WHERE Id = :k.Id].CaseNumber, r.Email_Error_Reference__c);
	}

	@IsTest
	static void test_firstErrorOfTheSameAddressStays() {
		Contact c = makeContact('first.bounce@example.com');
		Case k1 = new Case(Subject = 'First', ContactId = c.Id);
		Case k2 = new Case(Subject = 'Second', ContactId = c.Id);
		insert new List<Case>{ k1, k2 };
		EmailMessage m1 = makeMessage(k1.Id, 'first.bounce@example.com');
		EmailMessage m2 = makeMessage(k2.Id, 'first.bounce@example.com');
		bounce(m1.Id);
		bounce(m2.Id);
		runBatch();
		System.assertEquals(k1.Id, reload(c.Id).Email_Error_Case__c, 'the first error stays');
	}

	@IsTest
	static void test_anotherAddressReplacesTheError() {
		Contact c = makeContact('new.address@example.com');
		update new Contact(Id = c.Id, Email_Error_Source__c = 'Marketing', Email_Error_Date__c = Datetime.now().addDays(-5), Email_Error_Address__c = 'old.address@example.com');
		Case k = new Case(Subject = 'Replace', ContactId = c.Id);
		insert k;
		EmailMessage m = makeMessage(k.Id, 'new.address@example.com');
		bounce(m.Id);
		runBatch();
		Contact r = reload(c.Id);
		System.assertEquals('Service', r.Email_Error_Source__c);
		System.assertEquals('new.address@example.com', r.Email_Error_Address__c);
	}

	@IsTest
	static void test_mailNotRelatedToAnInvoiceOrCaseIsIgnored() {
		Contact c = makeContact('other.bounce@example.com');
		Account a = new Account(Name = 'Bounce account');
		insert a;
		EmailMessage m = makeMessage(a.Id, 'other.bounce@example.com');
		bounce(m.Id);
		runBatch();
		System.assertEquals(null, reload(c.Id).Email_Error_Source__c);
	}

	@IsTest
	static void test_unbouncedUpdateDoesNothing() {
		Contact c = makeContact('quiet.bounce@example.com');
		Case k = new Case(Subject = 'Quiet', ContactId = c.Id);
		insert k;
		EmailMessage m = makeMessage(k.Id, 'quiet.bounce@example.com');
		update new EmailMessage(Id = m.Id, Subject = 'Changed');
		System.assertEquals(false, [SELECT Email_Error_Pending__c FROM EmailMessage WHERE Id = :m.Id].Email_Error_Pending__c, 'an unbounced update is not flagged');
		System.assertEquals(null, reload(c.Id).Email_Error_Source__c);
	}

	@IsTest
	static void test_stampForAnInvoiceSource() {
		Contact c = makeContact('invoice.bounce@example.com');
		Svc_EmailBounce.Source s = new Svc_EmailBounce.Source();
		s.name = 'Invoice';
		s.reference = 'NL26900001';
		Contact upd = Svc_EmailBounce.stamp(c, s);
		System.assertEquals('Invoice', upd.Email_Error_Source__c);
		System.assertEquals('NL26900001', upd.Email_Error_Reference__c);
		System.assertEquals('invoice.bounce@example.com', upd.Email_Error_Address__c);
	}

	@IsTest
	static void test_noBatchSetupWhenNothingIsPending() {
		runBatch();
		System.assertEquals(0, [SELECT COUNT() FROM EmailMessage WHERE Email_Error_Pending__c = true]);
	}

	@IsTest
	static void test_batchIsADispatcherStepWithASmallScope() {
		Batch_EmailBounceSync b = new Batch_EmailBounceSync();
		b.setDispatcher('Day');
		System.assertEquals(50, b.getBatchSize());
	}
}
