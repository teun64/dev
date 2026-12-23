@IsTest
private class Test_Svc_ElectronicInvoiceFormat {

	@TestSetup
	static void setup() {
		Subscription25__Administration__c admin = Test_Data.createAdministration(true);
		String reseller = [SELECT Reseller__c FROM Subscription25__Administration__c WHERE Id = :admin.Id WITH SYSTEM_MODE].Reseller__c;
		List<Business_Entities__c> bes = [SELECT Id FROM Business_Entities__c WHERE Reseller__c = :reseller WITH SYSTEM_MODE LIMIT 1];
		Business_Entities__c be = bes.isEmpty() ? new Business_Entities__c(Name = 'Format test', Reseller__c = reseller) : bes[0];
		be.Electronic_Invoice_Format__c = 'None';
		Database.upsert(be, AccessLevel.SYSTEM_MODE);
		Database.update(new Subscription25__Administration__c(Id = admin.Id, Business_Entity__c = be.Id), AccessLevel.SYSTEM_MODE);
	}

	static Business_Entities__c entity() {
		return [SELECT Id, Reseller__c FROM Business_Entities__c WHERE Id IN (SELECT Business_Entity__c FROM Subscription25__Administration__c) WITH SYSTEM_MODE LIMIT 1];
	}

	static void setFormat(String format) {
		Database.update(new Business_Entities__c(Id = entity().Id, Electronic_Invoice_Format__c = format), AccessLevel.SYSTEM_MODE);
	}

	static String adminFormat() {
		return [SELECT Subscription25__Electronic_Invoice_Format__c FROM Subscription25__Administration__c WITH SYSTEM_MODE LIMIT 1].Subscription25__Electronic_Invoice_Format__c;
	}

	static Id rt(String devName) {
		return Schema.SObjectType.Account.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
	}

	static Account account(String devName) {
		Account acc = Test_Data.createAccount('UBL ' + devName, (String) null, devName, false);
		acc.Reseller_Name__c = entity().Reseller__c;
		Database.insert(acc, AccessLevel.SYSTEM_MODE);
		return acc;
	}

	static Boolean ubl(Id accId) {
		return [SELECT Subscription25__Include_UBL_In_Email__c FROM Account WHERE Id = :accId WITH SYSTEM_MODE].Subscription25__Include_UBL_In_Email__c;
	}

	@IsTest
	static void onlyPeppolIsCopiedToTheAdministration() {
		Test.startTest();
		setFormat('Peppol_BIS_3');
		System.assertEquals('Peppol_BIS_3', adminFormat());
		setFormat('Factur_X');
		System.assertEquals(null, adminFormat(), 'Factur-X is delivered by our hybrid PDF, so the package gets nothing');
		setFormat('Peppol_BIS_3');
		setFormat('XRechnung_3');
		System.assertEquals(null, adminFormat());
		setFormat('Peppol_BIS_3');
		setFormat('None');
		System.assertEquals(null, adminFormat());
		Test.stopTest();
	}

	@IsTest
	static void b2bAccountDefaultFollowsPeppol() {
		setFormat('Peppol_BIS_3');
		Account b2b = account('B2B');
		Account b2c = account('B2C');
		System.assertEquals(true, ubl(b2b.Id));
		System.assertEquals(false, ubl(b2c.Id));
	}

	@IsTest
	static void recordTypeChangeSetsAndClearsTheDefault() {
		setFormat('Peppol_BIS_3');
		Account acc = account('B2C');
		System.assertEquals(false, ubl(acc.Id));
		Database.update(new Account(Id = acc.Id, RecordTypeId = rt('B2B')), AccessLevel.SYSTEM_MODE);
		System.assertEquals(true, ubl(acc.Id), 'B2C -> B2B on a Peppol entity switches it on');
		Database.update(new Account(Id = acc.Id, RecordTypeId = rt('B2C')), AccessLevel.SYSTEM_MODE);
		System.assertEquals(false, ubl(acc.Id), 'B2B -> B2C clears it');
	}

	@IsTest
	static void nonPeppolEntityNeverSwitchesItOn() {
		setFormat('Factur_X');
		Account acc = account('B2B');
		System.assertEquals(false, ubl(acc.Id));
		Database.update(new Account(Id = acc.Id, Subscription25__Include_UBL_In_Email__c = true, Name = 'renamed'), AccessLevel.SYSTEM_MODE);
		System.assertEquals(true, ubl(acc.Id), 'only creation and a record type change apply the default, a manual choice stays');
	}

	@IsTest
	static void entityMoveOnlySwitchesOff() {
		setFormat('Peppol_BIS_3');
		String peppolReseller = entity().Reseller__c;
		String otherReseller = (peppolReseller == '5') ? '6' : '5';
		Database.insert(new Business_Entities__c(Name = 'Other test', Reseller__c = otherReseller, Electronic_Invoice_Format__c = 'Factur_X'), AccessLevel.SYSTEM_MODE);
		Account acc = account('B2B');
		System.assertEquals(true, ubl(acc.Id));
		Database.update(new Account(Id = acc.Id, Reseller_Name__c = otherReseller), AccessLevel.SYSTEM_MODE);
		System.assertEquals(false, ubl(acc.Id), 'moving to a non-Peppol entity switches it off');
		Database.update(new Account(Id = acc.Id, Reseller_Name__c = peppolReseller), AccessLevel.SYSTEM_MODE);
		System.assertEquals(false, ubl(acc.Id), 'moving to a Peppol entity never switches it on');
	}
}
