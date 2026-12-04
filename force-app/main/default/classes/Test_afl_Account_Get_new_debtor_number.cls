/**
 * Tests the autolaunched flow afl_Account_Get_new_debtor_number (Replace Debtor Number):
 * the financial system ids go to Historic_Debtor_Number__c, the ids are cleared on the account and on the
 * account contact relations, and the debtor number record itself is kept (Subscription25 blocks deleting it).
 */
@IsTest
private class Test_afl_Account_Get_new_debtor_number {

	@TestSetup
	static void setup() {
		Subscription25__Administration__c admin = Test_Data.createAdministration(true);
		Account acct = Test_Data.createAccount('Replace Debtor Account', (String) null, 'B2B', false);
		acct.Reseller_Name__c = '1';
		Database.insert(acct, AccessLevel.SYSTEM_MODE);
		Contact main = Test_Data.createContact(acct.Id, 'Main', null, 'main@replace.test', true);
		Contact invoice = Test_Data.createContact(acct.Id, 'Invoice', null, 'invoice@replace.test', true);
		Contact digital = Test_Data.createContact(acct.Id, 'Digital', null, 'digital@replace.test', true);
		Subscription25__Debtor_Number__c debNr = Test_Data.createDebtorNumber(admin.Id, acct.Id, false);
		Database.insert(debNr, AccessLevel.SYSTEM_MODE);

		Map<Id, AccountContactRelation> acrs = new Map<Id, AccountContactRelation>();
		for (AccountContactRelation acr : [SELECT Id, ContactId FROM AccountContactRelation WHERE AccountId = :acct.Id]) {
			acrs.put(acr.ContactId, acr);
		}
		List<AccountContactRelation> upd = new List<AccountContactRelation>{
			new AccountContactRelation(Id = acrs.get(main.Id).Id, Roles = 'Main', FinancialIdContact__c = 'c-main'),
			new AccountContactRelation(Id = acrs.get(invoice.Id).Id, Roles = 'Invoice', FinancialIdContact__c = 'c-invoice'),
			new AccountContactRelation(Id = acrs.get(digital.Id).Id, Roles = 'Digital', FinancialIdContact__c = 'c-digital')
		};
		Database.update(upd, AccessLevel.SYSTEM_MODE);
		Database.update(new Account(Id = acct.Id, FinancialIdAccount__c = 'acc-1', FinancialDebtorNumber__c = debNr.Subscription25__Debtor_Number__c,
			FinancialIdBankAccount__c = 'bank-1', FinancialIdBankMandate__c = 'mandate-1', FinancialIdInvoiceAddress__c = 'inv-1',
			FinancialIdBillingAddress__c = 'bill-1', FinancialIdShippingAddress__c = 'ship-1', FinancialIdVisitingAddress__c = 'visit-1'), AccessLevel.SYSTEM_MODE);
	}

	@IsTest
	static void replace_archivesIdsClearsThemKeepsDebtorNumber() {
		Account acct = [SELECT Id FROM Account WHERE Name = 'Replace Debtor Account' WITH SYSTEM_MODE LIMIT 1];
		Id debId = [SELECT Id FROM Subscription25__Debtor_Number__c WHERE Subscription25__Account__c = :acct.Id WITH SYSTEM_MODE].Id;

		Test.startTest();
		Flow.Interview.createInterview('afl_Account_Get_new_debtor_number', new Map<String, Object>{ 'rAccount' => acct }).start();
		Test.stopTest();

		Historic_Debtor_Number__c hist = [
			SELECT FinancialIdAccount__c, FinancialIdBankAccount__c, FinancialIdBankMandate__c, FinancialIdBillingAddress__c, FinancialIdInvoiceAddress__c,
				FinancialIdShippingAddress__c, FinancialIdVisitingAddress__c, FinancialIdContactMain__c, FinancialIdContactBilling__c,
				FinancialIdContactDigital__c, FinancialIdContactShipping__c, FinancialIdContactReminder__c
			FROM Historic_Debtor_Number__c WHERE Account__c = :acct.Id WITH SYSTEM_MODE
		];
		System.assertEquals('acc-1', hist.FinancialIdAccount__c);
		System.assertEquals('bank-1', hist.FinancialIdBankAccount__c);
		System.assertEquals('mandate-1', hist.FinancialIdBankMandate__c);
		System.assertEquals('bill-1', hist.FinancialIdBillingAddress__c);
		System.assertEquals('inv-1', hist.FinancialIdInvoiceAddress__c);
		System.assertEquals('ship-1', hist.FinancialIdShippingAddress__c);
		System.assertEquals('visit-1', hist.FinancialIdVisitingAddress__c);
		System.assertEquals('c-main', hist.FinancialIdContactMain__c);
		System.assertEquals('c-invoice', hist.FinancialIdContactBilling__c);
		System.assertEquals('c-digital', hist.FinancialIdContactDigital__c);
		System.assertEquals(null, hist.FinancialIdContactShipping__c);
		System.assertEquals(null, hist.FinancialIdContactReminder__c);

		Account after = [
			SELECT FinancialDebtorNumber__c, FinancialIdAccount__c, FinancialIdBankAccount__c, FinancialIdBankMandate__c, FinancialIdBillingAddress__c,
				FinancialIdInvoiceAddress__c, FinancialIdShippingAddress__c, FinancialIdVisitingAddress__c, FinancialReplaceDebtorNumber__c
			FROM Account WHERE Id = :acct.Id WITH SYSTEM_MODE
		];
		System.assert(String.isBlank(after.FinancialDebtorNumber__c));
		System.assert(String.isBlank(after.FinancialIdAccount__c));
		System.assert(String.isBlank(after.FinancialIdBankAccount__c));
		System.assert(String.isBlank(after.FinancialIdBankMandate__c));
		System.assert(String.isBlank(after.FinancialIdBillingAddress__c));
		System.assert(String.isBlank(after.FinancialIdInvoiceAddress__c));
		System.assert(String.isBlank(after.FinancialIdShippingAddress__c));
		System.assert(String.isBlank(after.FinancialIdVisitingAddress__c));
		System.assertEquals(true, after.FinancialReplaceDebtorNumber__c);

		for (AccountContactRelation acr : [SELECT FinancialIdContact__c FROM AccountContactRelation WHERE AccountId = :acct.Id WITH SYSTEM_MODE]) {
			System.assert(String.isBlank(acr.FinancialIdContact__c), 'Contact id cleared on every relation');
		}
		System.assertEquals(1, [SELECT COUNT() FROM Subscription25__Debtor_Number__c WHERE Id = :debId WITH SYSTEM_MODE], 'Debtor number record is kept');
	}
}
