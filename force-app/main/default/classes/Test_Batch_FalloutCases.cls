@IsTest
private class Test_Batch_FalloutCases {

	@IsTest
	static void test_oneCaseWithTheMissedCampaigns() {
		Account a = new Account(Name = 'Fallout case account');
		insert a;
		Contact c = new Contact(AccountId = a.Id, LastName = 'Bounced', Email = 'bounced@example.com.invalid');
		insert c;
		update new Contact(Id = c.Id, Email_Error_Source__c = 'Marketing', Email_Error_Date__c = Datetime.now().addDays(-1), Email_Error_Address__c = c.Email, Email_Error_Reference__c = 'Price');
		Campaign f = new Campaign(Name = 'Price - MiBlack - Fallout', IsActive = true);
		insert f;
		insert new CampaignMember(CampaignId = f.Id, ContactId = c.Id);
		Test.startTest();
		Database.executeBatch(new Batch_FalloutCases(null), 20);
		Test.stopTest();
		Contact r = [SELECT Email_Error_Followup_Case__c FROM Contact WHERE Id = :c.Id];
		System.assertNotEquals(null, r.Email_Error_Followup_Case__c);
		Case k = [SELECT Subject, Description FROM Case WHERE Id = :r.Email_Error_Followup_Case__c];
		System.assert(k.Subject.startsWith('Email error Marketing: bounced@example.com.invalid'), k.Subject);
		System.assert(k.Description.contains('- Price - MiBlack'), k.Description);
		// second run: no second case
		Database.executeBatch(new Batch_FalloutCases(null), 20);
		System.assertEquals(1, [SELECT COUNT() FROM Case WHERE ContactId = :c.Id]);
	}
}
