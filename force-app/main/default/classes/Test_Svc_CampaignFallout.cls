@IsTest
private class Test_Svc_CampaignFallout {

	@TestSetup
	static void makeData() {
		insert new PreferenceTokenConfig__c(SetupOwnerId = UserInfo.getOrganizationId(), Secret__c = 'unit-test-secret', Base_Url__c = 'https://example.my.site.com/customerhub');
		insert new Subscription25__Schedulable_Class__c(Name = 'Batch_MarketingBounceSync', Subscription25__Unique_Name__c = 'Batch_MarketingBounceSync');
	}

	private static Svc_MarketingBounce.Bounce bounce(Id contactId, Id campaignId) {
		Svc_MarketingBounce.Bounce b = new Svc_MarketingBounce.Bounce();
		b.contactId = contactId;
		b.campaignId = campaignId;
		b.bounceType = 'HARD';
		return b;
	}

	private static Contact makeContact(String last) {
		Contact c = new Contact(FirstName = 'Fall', LastName = last, Email = last.toLowerCase() + '@example.com.invalid');
		insert c;
		return c;
	}

	@IsTest
	static void test_switchOnBuildsTheSameStructureAndAddsTheMembers() {
		Campaign main = new Campaign(Name = 'PI main', Type = 'Email', Collect_Fallout__c = true);
		insert main;
		Campaign a = new Campaign(Name = 'PI A', Type = 'Email', ParentId = main.Id);
		Campaign b = new Campaign(Name = 'PI B', Type = 'Email', ParentId = main.Id);
		insert new List<Campaign>{ a, b };
		Contact c1 = makeContact('One');
		Contact c2 = makeContact('Two');
		Integer added = Svc_CampaignFallout.collect(new List<Svc_MarketingBounce.Bounce>{ bounce(c1.Id, a.Id), bounce(c2.Id, b.Id), bounce(c1.Id, b.Id) });
		System.assertEquals(3, added);
		Campaign fmain = [SELECT Id, Name FROM Campaign WHERE Name = 'PI main - Fallout'];
		System.assertEquals(fmain.Id, [SELECT Fallout_Campaign__c FROM Campaign WHERE Id = :main.Id].Fallout_Campaign__c);
		System.assertEquals(1, [SELECT COUNT() FROM Campaign WHERE Name = 'PI main - Fallout'], 'one Fallout main');
		Campaign fa = [SELECT Id, ParentId FROM Campaign WHERE Name = 'PI A - Fallout'];
		System.assertEquals(fmain.Id, fa.ParentId);
		System.assertEquals(1, [SELECT COUNT() FROM CampaignMember WHERE CampaignId = :fa.Id AND ContactId = :c1.Id]);
		System.assertEquals(2, [SELECT COUNT() FROM CampaignMember WHERE Campaign.Name = 'PI B - Fallout']);
		// second run: nothing new, no duplicate campaigns
		System.assertEquals(0, Svc_CampaignFallout.collect(new List<Svc_MarketingBounce.Bounce>{ bounce(c1.Id, a.Id) }));
		System.assertEquals(1, [SELECT COUNT() FROM Campaign WHERE Name = 'PI A - Fallout']);
	}

	@IsTest
	static void test_switchOffDoesNothing() {
		Campaign main = new Campaign(Name = 'PI off', Type = 'Email');
		insert main;
		Campaign a = new Campaign(Name = 'PI off A', Type = 'Email', ParentId = main.Id);
		insert a;
		System.assertEquals(0, Svc_CampaignFallout.collect(new List<Svc_MarketingBounce.Bounce>{ bounce(makeContact('Off').Id, a.Id) }));
		System.assertEquals(0, [SELECT COUNT() FROM Campaign WHERE Name LIKE '%Fallout']);
	}

	@IsTest
	static void test_campaignWithoutParentIsItsOwnMainAndNameResolves() {
		Campaign solo = new Campaign(Name = 'PI solo', Type = 'Email', Collect_Fallout__c = true);
		insert solo;
		Contact c = makeContact('Solo');
		Svc_MarketingBounce.Bounce b = bounce(c.Id, null);
		b.reference = 'PI solo';
		System.assertEquals(1, Svc_CampaignFallout.collect(new List<Svc_MarketingBounce.Bounce>{ b }));
		System.assertEquals(1, [SELECT COUNT() FROM CampaignMember WHERE Campaign.Name = 'PI solo - Fallout' AND ContactId = :c.Id]);
	}

	@IsTest
	static void test_batchCollectsEveryCampaignOfTheContactAndIgnoresAChangedAddress() {
		Campaign main = new Campaign(Name = 'PI batch', Type = 'Email', Collect_Fallout__c = true);
		insert main;
		Campaign a = new Campaign(Name = 'PI batch A', Type = 'Email', ParentId = main.Id);
		Campaign b = new Campaign(Name = 'PI batch B', Type = 'Email', ParentId = main.Id);
		insert new List<Campaign>{ a, b };
		Contact multi = makeContact('Multi');
		Contact moved = makeContact('Moved');
		Svc_MarketingBounce.testRows = new List<Map<String, Object>>{
			new Map<String, Object>{ 'individualId' => String.valueOf(multi.Id), 'bounceType' => 'HARD', 'address' => multi.Email, 'time' => Datetime.now().addHours(-2), 'messageId' => 'M1' },
			new Map<String, Object>{ 'individualId' => String.valueOf(multi.Id), 'bounceType' => 'SOFT', 'address' => multi.Email, 'time' => Datetime.now().addHours(-1), 'messageId' => 'M2' },
			new Map<String, Object>{ 'individualId' => String.valueOf(moved.Id), 'bounceType' => 'HARD', 'address' => 'old.address@example.com.invalid', 'time' => Datetime.now().addHours(-1), 'messageId' => 'M1' } };
		Svc_MarketingBounce.testMessages = new List<Map<String, String>>{
			new Map<String, String>{ 'id' => 'M1', 'campaignId' => String.valueOf(a.Id), 'name' => 'm1' },
			new Map<String, String>{ 'id' => 'M2', 'campaignId' => String.valueOf(b.Id), 'name' => 'm2' } };
		Map<Id, Svc_MarketingBounce.Bounce> fetched = Svc_MarketingBounce.fetchBounces(Datetime.now().addDays(-7));
		Test.startTest();
		Database.executeBatch(new Batch_MarketingBounceSync(fetched, null), 100);
		Test.stopTest();
		System.assertEquals(1, [SELECT COUNT() FROM CampaignMember WHERE Campaign.Name = 'PI batch A - Fallout' AND ContactId = :multi.Id]);
		System.assertEquals(1, [SELECT COUNT() FROM CampaignMember WHERE Campaign.Name = 'PI batch B - Fallout' AND ContactId = :multi.Id], 'a second campaign of the same contact is collected too');
		System.assertEquals(0, [SELECT COUNT() FROM CampaignMember WHERE Campaign.Name LIKE 'PI batch%Fallout' AND ContactId = :moved.Id], 'address changed after the bounce');
	}

	@IsTest
	static void test_fallbackBounceCommentsTheCaseOfTheOriginalContactOnce() {
		Account a = new Account(Name = 'Fallback account');
		insert a;
		Contact original = new Contact(AccountId = a.Id, LastName = 'Original', Email = 'original@example.com.invalid');
		Contact invoice = new Contact(AccountId = a.Id, LastName = 'Invoice', Email = 'invoice@example.com.invalid');
		insert original;
		insert invoice;
		update new Contact(Id = original.Id, Email_Error_Source__c = 'Marketing', Email_Error_Date__c = Datetime.now().addDays(-2), Email_Error_Address__c = original.Email, Email_Error_Reference__c = 'PI');
		Campaign fb = new Campaign(Name = 'PI A - Fallback', Type = 'Email');
		insert fb;
		insert new CampaignMember(CampaignId = fb.Id, ContactId = invoice.Id, Original_Contact__c = original.Id);
		Svc_MarketingBounce.Bounce b = bounce(invoice.Id, fb.Id);
		System.assertEquals(1, Svc_CampaignFallout.fallbackFailed(new List<Svc_MarketingBounce.Bounce>{ b }));
		System.assertEquals(0, Svc_CampaignFallout.fallbackFailed(new List<Svc_MarketingBounce.Bounce>{ b }), 'second night: no duplicate comment');
		Id caseId = [SELECT Email_Error_Followup_Case__c FROM Contact WHERE Id = :original.Id].Email_Error_Followup_Case__c;
		System.assertNotEquals(null, caseId);
		System.assertEquals(1, [SELECT COUNT() FROM CaseComment WHERE ParentId = :caseId]);
		System.assertEquals(0, [SELECT COUNT() FROM Campaign WHERE Name LIKE '%Fallback - Fallout']);
	}
}
