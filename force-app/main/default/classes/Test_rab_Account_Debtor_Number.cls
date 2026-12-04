/**
 * Tests the record-triggered flow rab_Account_Debtor_Number (one Subscription25 debtor number per account).
 * The validation rule vr_FinancialDebtorNumberClear is tested in Test_FinancialSystemFlows (goes live later).
 */
@IsTest
private class Test_rab_Account_Debtor_Number {

	@TestSetup
	static void setup() {
		Test_Data.createAdministration(true); // External_ID__c = 1 (Netherlands)
		Subscription25__Administration__c adminUK = Test_Data.createAdministration(false);
		adminUK.Name = 'United Kingdom';
		adminUK.External_ID__c = 6;
		adminUK.Subscription25__Twinfield_Company_Code__c = '1234509877';
		adminUK.Reseller__c = '6';
		adminUK.Subscription25__Invoice_Number_Prefix__c = 'UKT';
		Database.insert(adminUK);
		Account acc = Test_Data.createAccount('Debtor Test', '12345', 'B2B', true);
	}

	static Account account() {
		return [SELECT Id FROM Account WHERE Name = 'Debtor Test' LIMIT 1];
	}

	static List<Subscription25__Debtor_Number__c> debtorNumbers(Id accId) {
		return [
			SELECT Id, Subscription25__Administration__r.External_ID__c, Subscription25__Composite_Key__c, Subscription25__Debtor_Number__c
			FROM Subscription25__Debtor_Number__c WHERE Subscription25__Account__c = :accId WITH SYSTEM_MODE
		];
	}

	@IsTest
	static void debtorNumberSet_createsRecord() {
		Account acc = account();
		Test.startTest();
		Database.update(new Account(Id = acc.Id, FinancialDebtorNumber__c = '55555', FinancialIdAccount__c = 'acc-guid'), AccessLevel.SYSTEM_MODE);
		Test.stopTest();

		List<Subscription25__Debtor_Number__c> debNrs = debtorNumbers(acc.Id);
		System.assertEquals(1, debNrs.size());
		System.assertEquals('55555', debNrs[0].Subscription25__Debtor_Number__c);
		System.assertEquals(1, debNrs[0].Subscription25__Administration__r.External_ID__c);
		System.assert(debNrs[0].Subscription25__Composite_Key__c.startsWith(String.valueOf(acc.Id)), debNrs[0].Subscription25__Composite_Key__c);
	}

	@IsTest
	static void numberChange_updatesSameRecord() {
		Account acc = account();
		Database.update(new Account(Id = acc.Id, FinancialDebtorNumber__c = '55555'), AccessLevel.SYSTEM_MODE);
		Id firstId = debtorNumbers(acc.Id)[0].Id;

		Test.startTest();
		Database.update(new Account(Id = acc.Id, FinancialDebtorNumber__c = '55556'), AccessLevel.SYSTEM_MODE);
		Test.stopTest();

		List<Subscription25__Debtor_Number__c> debNrs = debtorNumbers(acc.Id);
		System.assertEquals(1, debNrs.size());
		System.assertEquals(firstId, debNrs[0].Id, 'Same record, updated in place');
		System.assertEquals('55556', debNrs[0].Subscription25__Debtor_Number__c);
	}

	@IsTest
	static void financialEntityChange_replacesRecord() {
		Account acc = account();
		Database.update(new Account(Id = acc.Id, FinancialDebtorNumber__c = '55555'), AccessLevel.SYSTEM_MODE);

		Test.startTest();
		Database.update(new Account(Id = acc.Id, Reseller_Name__c = '6'), AccessLevel.SYSTEM_MODE);
		Test.stopTest();

		List<Subscription25__Debtor_Number__c> debNrs = debtorNumbers(acc.Id);
		System.assertEquals(1, debNrs.size(), 'Only one debtor number per account: the old administration is deleted');
		System.assertEquals(6, debNrs[0].Subscription25__Administration__r.External_ID__c);
	}
}
