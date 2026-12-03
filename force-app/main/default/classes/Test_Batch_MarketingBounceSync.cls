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
		return [SELECT Id, Email, Marketing_Bounce_Type__c, Marketing_Bounce_Date__c, Marketing_Bounce_Address__c FROM Contact WHERE Id = :id];
	}

	private static void run() {
		Test.startTest();
		Database.executeBatch(new Batch_MarketingBounceSync(), 100);
		Test.stopTest();
	}

	@IsTest
	static void test_hardBounceIsCopiedToTheContact() {
		Contact c = makeContact('Hard', 'bounce.hard@example.com');
		Svc_MarketingBounce.testRows = new List<Map<String, Object>>{ row(c.Id, 'HARD', 'Bounce.Hard@example.com') };
		run();
		Contact r = reload(c.Id);
		System.assertEquals('HARD', r.Marketing_Bounce_Type__c);
		System.assertNotEquals(null, r.Marketing_Bounce_Date__c);
		System.assertEquals('Bounce.Hard@example.com', r.Marketing_Bounce_Address__c);
	}

	@IsTest
	static void test_worstBounceWinsAndASoftNeverDowngradesAHard() {
		Contact c = makeContact('Worst', 'bounce.worst@example.com');
		Svc_MarketingBounce.testRows = new List<Map<String, Object>>{ row(c.Id, 'SOFT', 'bounce.worst@example.com'), row(c.Id, 'HARD', 'bounce.worst@example.com') };
		run();
		Contact r = reload(c.Id);
		System.assertEquals('HARD', r.Marketing_Bounce_Type__c, 'worst of the two');
		Svc_MarketingBounce.Bounce soft = new Svc_MarketingBounce.Bounce();
		soft.contactId = c.Id; soft.bounceType = 'SOFT'; soft.address = 'bounce.worst@example.com'; soft.bounceTime = Datetime.now();
		System.assertEquals(null, Svc_MarketingBounce.apply(r, soft), 'a later soft bounce does not downgrade a hard one');
	}

	@IsTest
	static void test_bounceOfAnOldAddressIsIgnored() {
		Contact c = makeContact('Moved', 'bounce.new@example.com');
		Svc_MarketingBounce.testRows = new List<Map<String, Object>>{ row(c.Id, 'HARD', 'bounce.old@example.com') };
		run();
		System.assertEquals(null, reload(c.Id).Marketing_Bounce_Type__c, 'the address was changed after the bounce');
	}

	@IsTest
	static void test_bounceIsClearedWhenTheAddressIsFixed() {
		Contact c = makeContact('Fixed', 'bounce.typo@example.com');
		update new Contact(Id = c.Id, Marketing_Bounce_Type__c = 'HARD', Marketing_Bounce_Date__c = Datetime.now().addDays(-1), Marketing_Bounce_Address__c = 'bounce.typo@example.com');
		update new Contact(Id = c.Id, Email = 'bounce.fixed@example.com');
		Svc_MarketingBounce.testRows = new List<Map<String, Object>>();
		run();
		Contact r = reload(c.Id);
		System.assertEquals(null, r.Marketing_Bounce_Type__c);
		System.assertEquals(null, r.Marketing_Bounce_Date__c);
		System.assertEquals(null, r.Marketing_Bounce_Address__c);
	}

	@IsTest
	static void test_unchangedAddressKeepsTheBounce() {
		Contact c = makeContact('Kept', 'bounce.kept@example.com');
		update new Contact(Id = c.Id, Marketing_Bounce_Type__c = 'HARD', Marketing_Bounce_Date__c = Datetime.now().addDays(-1), Marketing_Bounce_Address__c = 'Bounce.Kept@example.com');
		Svc_MarketingBounce.testRows = new List<Map<String, Object>>();
		run();
		System.assertEquals('HARD', reload(c.Id).Marketing_Bounce_Type__c, 'same address (case-insensitive): still bounced');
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
