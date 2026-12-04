@IsTest
private class Test_Batch_MarketingBounceSync {

	@TestSetup
	static void makeData() {
		insert new PreferenceTokenConfig__c(SetupOwnerId = UserInfo.getOrganizationId(), Secret__c = 'unit-test-secret', Base_Url__c = 'https://example.my.site.com/customerhub');
		insert new Subscription25__Schedulable_Class__c(Name = 'Batch_MarketingBounceSync', Subscription25__Unique_Name__c = 'Batch_MarketingBounceSync');
	}

	private static Contact makeContact(String last, String email) {
		Contact c = new Contact(FirstName = 'Bounce', LastName = last, Email = email);
		insert c;
		return c;
	}

	private static Map<String, Object> row(Id contactId, String type, String address) {
		return new Map<String, Object>{ 'individualId' => String.valueOf(contactId), 'bounceType' => type, 'address' => address, 'time' => Datetime.now().addHours(-2) };
	}

	private static Contact reload(Id id) {
		return [SELECT Id, Email, Email_Error_Source__c, Email_Error_Type__c, Email_Error_Date__c, Email_Error_Address__c FROM Contact WHERE Id = :id];
	}

	// stage 2 (a chained batch does not run in a test): the bounces are fetched here, as stage 1 does in its execute
	private static void run() {
		Map<Id, Svc_MarketingBounce.Bounce> fetched = Svc_MarketingBounce.fetchBounces(Datetime.now().addDays(-Svc_MarketingBounce.LOOKBACK_DAYS));
		Test.startTest();
		Database.executeBatch(new Batch_MarketingBounceSync(fetched, null), 100);
		Test.stopTest();
	}

	@IsTest
	static void test_stageOneFetchesInExecuteAndStartsStageTwo() {
		Contact c = makeContact('Stage', 'bounce.stage@example.com');
		Svc_MarketingBounce.testRows = new List<Map<String, Object>>{ row(c.Id, 'HARD', 'bounce.stage@example.com') };
		Test.startTest();
		Database.executeBatch(new Batch_MarketingBounceSync(), 100);
		Test.stopTest();
		System.assert([SELECT COUNT() FROM AsyncApexJob WHERE ApexClass.Name = 'Batch_MarketingBounceSync' AND JobType = 'BatchApex'] >= 1, 'stage 1 ran');
		System.assertEquals('Marketing', reload(c.Id).Email_Error_Source__c, 'stage 2 processed the fetched bounce');
	}

	@IsTest
	static void test_hardBounceIsCopiedToTheContact() {
		Contact c = makeContact('Hard', 'bounce.hard@example.com');
		Svc_MarketingBounce.testRows = new List<Map<String, Object>>{ row(c.Id, 'HARD', 'Bounce.Hard@example.com') };
		run();
		Contact r = reload(c.Id);
		System.assertEquals('HARD', r.Email_Error_Type__c);
		System.assertNotEquals(null, r.Email_Error_Date__c);
		System.assertEquals('Bounce.Hard@example.com', r.Email_Error_Address__c);
	}

	@IsTest
	static void test_marketingBounceStampsSourceAndCampaign() {
		Contact c = makeContact('Source', 'bounce.source@example.com');
		Campaign camp = new Campaign(Name = 'Bounce campaign');
		insert camp;
		Map<String, Object> r = row(c.Id, 'HARD', 'bounce.source@example.com');
		r.put('messageId', 'MSG1');
		Svc_MarketingBounce.testMessages = new List<Map<String, String>>{ new Map<String, String>{ 'id' => 'MSG1', 'campaignId' => String.valueOf(camp.Id), 'name' => 'Message name' } };
		Svc_MarketingBounce.testRows = new List<Map<String, Object>>{ r };
		run();
		Contact res = [SELECT Email_Error_Source__c, Email_Error_Reference__c, Email_Error_Campaign__c FROM Contact WHERE Id = :c.Id];
		System.assertEquals('Marketing', res.Email_Error_Source__c);
		System.assertEquals('Bounce campaign', res.Email_Error_Reference__c);
		System.assertEquals(camp.Id, res.Email_Error_Campaign__c);
	}

	@IsTest
	static void test_otherSourceOnTheSameAddressStays() {
		Contact c = makeContact('Other', 'bounce.invoice@example.com');
		update new Contact(Id = c.Id, Email_Error_Source__c = 'Invoice', Email_Error_Date__c = Datetime.now().addDays(-1), Email_Error_Address__c = 'bounce.invoice@example.com', Email_Error_Reference__c = 'NL26900001');
		Svc_MarketingBounce.testRows = new List<Map<String, Object>>{ row(c.Id, 'HARD', 'bounce.invoice@example.com') };
		run();
		Contact res = [SELECT Email_Error_Source__c, Email_Error_Type__c, Email_Error_Reference__c FROM Contact WHERE Id = :c.Id];
		System.assertEquals('Invoice', res.Email_Error_Source__c, 'the first source stays');
		System.assertEquals('NL26900001', res.Email_Error_Reference__c);
		System.assertEquals('HARD', res.Email_Error_Type__c, 'the type is added');
	}

	@IsTest
	static void test_worstBounceWinsAndASoftNeverDowngradesAHard() {
		Contact c = makeContact('Worst', 'bounce.worst@example.com');
		Svc_MarketingBounce.testRows = new List<Map<String, Object>>{ row(c.Id, 'SOFT', 'bounce.worst@example.com'), row(c.Id, 'HARD', 'bounce.worst@example.com') };
		run();
		Contact r = reload(c.Id);
		System.assertEquals('HARD', r.Email_Error_Type__c, 'worst of the two');
		Svc_MarketingBounce.Bounce soft = new Svc_MarketingBounce.Bounce();
		soft.contactId = c.Id; soft.bounceType = 'SOFT'; soft.address = 'bounce.worst@example.com'; soft.bounceTime = Datetime.now();
		System.assertEquals(null, Svc_MarketingBounce.apply(r, soft), 'a later soft bounce does not downgrade a hard one');
	}

	@IsTest
	static void test_bounceOfAnOldAddressIsIgnored() {
		Contact c = makeContact('Moved', 'bounce.new@example.com');
		Svc_MarketingBounce.testRows = new List<Map<String, Object>>{ row(c.Id, 'HARD', 'bounce.old@example.com') };
		run();
		System.assertEquals(null, reload(c.Id).Email_Error_Type__c, 'the address was changed after the bounce');
	}

	@IsTest
	static void test_bounceIsClearedWhenTheAddressIsFixed() {
		Contact c = makeContact('Fixed', 'bounce.typo@example.com');
		update new Contact(Id = c.Id, Email_Error_Type__c = 'HARD', Email_Error_Date__c = Datetime.now().addDays(-1), Email_Error_Address__c = 'bounce.typo@example.com');
		update new Contact(Id = c.Id, Email = 'bounce.fixed@example.com');
		Svc_MarketingBounce.testRows = new List<Map<String, Object>>();
		run();
		Contact r = reload(c.Id);
		System.assertEquals(null, r.Email_Error_Type__c);
		System.assertEquals(null, r.Email_Error_Date__c);
		System.assertEquals(null, r.Email_Error_Address__c);
	}

	@IsTest
	static void test_unchangedAddressKeepsTheBounce() {
		Contact c = makeContact('Kept', 'bounce.kept@example.com');
		update new Contact(Id = c.Id, Email_Error_Type__c = 'HARD', Email_Error_Date__c = Datetime.now().addDays(-1), Email_Error_Address__c = 'Bounce.Kept@example.com');
		Svc_MarketingBounce.testRows = new List<Map<String, Object>>();
		run();
		System.assertEquals('HARD', reload(c.Id).Email_Error_Type__c, 'same address (case-insensitive): still bounced');
	}

	@IsTest
	static void test_unconvertedLeadAndUnknownTypeAreIgnored() {
		Lead l = new Lead(LastName = 'BounceLead', Company = 'X', Email = 'bounce.lead@example.com');
		insert l;
		Contact c = makeContact('Other', 'bounce.other@example.com');
		Svc_MarketingBounce.testRows = new List<Map<String, Object>>{ row(l.Id, 'HARD', 'bounce.lead@example.com'), row(c.Id, 'WEIRD', 'bounce.other@example.com') };
		System.assertEquals(0, Svc_MarketingBounce.fetchBounces(Datetime.now().addDays(-3)).size());
	}

	@IsTest
	static void test_noDataCloudReturnsNothing() {
		Svc_MarketingBounce.testRows = null;
		System.assertEquals(0, Svc_MarketingBounce.fetchBounces(Datetime.now().addDays(-3)).size(), 'orgs without Data Cloud do not fail');
	}
}
