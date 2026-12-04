/**
 * Tests the live open items lookup (Util_FinancialSystemReceivables) and its LWC controller (Ctrl_FinancialOpenItems).
 */
@IsTest
private class Test_Util_FinancialSystemReceivables {

	public class ReceivablesSim implements HttpCalloutMock {
		public List<String> calls = new List<String>();
		public Integer status = 200;
		public String body = '{"d":{"results":[]}}';

		public HttpResponse respond(HttpRequest req) {
			this.calls.add(req.getMethod() + ' ' + req.getEndpoint());
			HttpResponse res = new HttpResponse();
			res.setHeader('X-RateLimit-Limit', '5000');
			res.setHeader('X-RateLimit-Remaining', '4000');
			res.setHeader('X-RateLimit-Minutely-Remaining', '50');
			res.setStatusCode(this.status);
			res.setBody(this.body);
			return res;
		}
	}

	static String exactDate(Integer daysFromToday) {
		return '/Date(' + Datetime.newInstanceGmt(System.today().addDays(daysFromToday), Time.newInstance(0, 0, 0, 0)).getTime() + ')/';
	}

	@TestSetup
	static void setup() {
		Subscription25__Administration__c admin = Test_Data.createAdministration(false);
		admin.Acceptance_Environment_Available__c = true;
		Database.insert(admin, AccessLevel.SYSTEM_MODE);
		Account acc = Test_Data.createAccount('Open Items Account', (String) null, 'B2B', false);
		acc.Reseller_Name__c = '1';
		Database.insert(acc, AccessLevel.SYSTEM_MODE);
	}

	static Account acct(String exactId) {
		Account a = [SELECT Id FROM Account WHERE Name = 'Open Items Account' WITH SYSTEM_MODE LIMIT 1];
		Database.update(new Account(Id = a.Id, FinancialIdAccount__c = exactId), AccessLevel.SYSTEM_MODE);
		return a;
	}

	@IsTest
	static void notLinked_noCallout() {
		Account a = acct(null);
		ReceivablesSim sim = new ReceivablesSim();
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemReceivables.OpenItems r = Util_FinancialSystemReceivables.getOpenItems(a.Id);
		Test.stopTest();

		System.assertEquals('NOT_LINKED', r.status);
		System.assertEquals(0, sim.calls.size(), 'no call without a financial system id');
	}

	@IsTest
	static void openItems_totalsOverdueAndSortedByDueDate() {
		Account a = acct('acc-guid-1');
		ReceivablesSim sim = new ReceivablesSim();
		sim.body = '{"d":{"results":['
			+ '{"InvoiceNumber":2001,"EntryNumber":10,"Description":"Later","Amount":50.5,"CurrencyCode":"EUR","InvoiceDate":"' + exactDate(-5) + '","DueDate":"' + exactDate(20) + '"},'
			+ '{"InvoiceNumber":1001,"EntryNumber":9,"Description":"Old","Amount":100.25,"CurrencyCode":"EUR","InvoiceDate":"' + exactDate(-60) + '","DueDate":"' + exactDate(-30) + '","YourRef":"PO-1"},'
			+ '{"InvoiceNumber":1500,"EntryNumber":11,"Amount":-10,"CurrencyCode":"EUR","DueDate":"' + exactDate(-3) + '"}'
			+ ']}}';
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemReceivables.OpenItems r = Util_FinancialSystemReceivables.getOpenItems(a.Id);
		Test.stopTest();

		System.assertEquals('OK', r.status, '' + r.message);
		System.assertEquals(3, r.count);
		System.assertEquals(140.75, r.total);
		System.assertEquals('EUR', r.currencyCode);
		System.assertEquals(2, r.overdueCount, 'the -30 and -3 days items are overdue');
		System.assertEquals(30, r.oldestOverdueDays);
		System.assertEquals('1001', r.items[0].invoiceNumber, 'oldest due date first');
		System.assertEquals(30, r.items[0].daysOverdue);
		System.assertEquals('PO-1', r.items[0].yourRef);
		System.assertEquals(0, r.items[2].daysOverdue, 'not yet due');
		System.assertEquals(1, sim.calls.size());
		System.assert(sim.calls[0].contains('ReceivablesList'), sim.calls[0]);
		System.assert(sim.calls[0].contains('acc-guid-1'), 'filtered on the account id: ' + sim.calls[0]);
	}

	@IsTest
	static void noOpenItems_okWithZero() {
		Account a = acct('acc-guid-1');
		Test.setMock(HttpCalloutMock.class, new ReceivablesSim());

		Test.startTest();
		Util_FinancialSystemReceivables.OpenItems r = Util_FinancialSystemReceivables.getOpenItems(a.Id);
		Test.stopTest();

		System.assertEquals('OK', r.status, '' + r.message);
		System.assertEquals(0, r.count);
		System.assertEquals(0, r.total);
	}

	@IsTest
	static void forbidden_friendlyError() {
		Account a = acct('acc-guid-1');
		ReceivablesSim sim = new ReceivablesSim();
		sim.status = 403;
		sim.body = '{"error":{"code":"","message":{"lang":"","value":"Forbidden"}}}';
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemReceivables.OpenItems r = Util_FinancialSystemReceivables.getOpenItems(a.Id);
		Test.stopTest();

		System.assertEquals('ERROR', r.status);
		System.assert(r.message.contains('refused'), r.message);
	}

	@IsTest
	static void rateLimited_busyMessage() {
		Account a = acct('acc-guid-1');
		ReceivablesSim sim = new ReceivablesSim();
		sim.status = 429;
		sim.body = '{}';
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemReceivables.OpenItems r = Util_FinancialSystemReceivables.getOpenItems(a.Id);
		Test.stopTest();

		System.assertEquals('ERROR', r.status);
		System.assert(r.message.contains('busy'), r.message);
	}

	@IsTest
	static void readCredential_ownOrFallbackToTm() {
		Subscription25__Administration__c admin = Util_FinancialSystem.getAdministrationForReseller('1');
		Business_Entities__c e = new Business_Entities__c(Name = 'NL', Reseller__c = '1', FinSys_TM__c = 'nc_tm_test');
		Database.insert(e, AccessLevel.SYSTEM_MODE);
		Util_FinancialSystem.entitiesByReseller = null;
		System.assertEquals('nc_tm_test', Util_FinancialSystem.namedCredential(admin, Util_FinancialSystem.CredentialPurpose.READ), 'no RO credential: the TM credential');
		System.assertEquals('nc_tm_test', Util_FinancialSystem.namedCredential(admin, Util_FinancialSystem.CredentialPurpose.SYNC));

		Database.update(new Business_Entities__c(Id = e.Id, FinSys_RO__c = 'nc_ro_test'), AccessLevel.SYSTEM_MODE);
		Util_FinancialSystem.entitiesByReseller = null;
		System.assertEquals('nc_ro_test', Util_FinancialSystem.namedCredential(admin, Util_FinancialSystem.CredentialPurpose.READ), 'own read-only credential');
		System.assertEquals('nc_tm_test', Util_FinancialSystem.namedCredential(admin, Util_FinancialSystem.CredentialPurpose.SYNC), 'SYNC unchanged');
		Util_FinancialSystem.Limits lim = Util_FinancialSystem.getLimits(admin, Util_FinancialSystem.CredentialPurpose.READ);
		System.assertEquals(null, lim.ownerId, 'RO limit state is never written to the administration');
		System.assertEquals(false, lim.onEntity);
	}

	@IsTest
	static void controller_requiresCustomPermission() {
		Account a = acct('acc-guid-1');
		Test.setMock(HttpCalloutMock.class, new ReceivablesSim());
		System.assertEquals(false, Ctrl_FinancialOpenItems.hasAccess());
		try {
			Ctrl_FinancialOpenItems.getOpenItems(a.Id);
			System.assert(false, 'expected AuraHandledException');
		} catch (AuraHandledException e) {
			System.assert(e.getMessage().contains('do not have access') || e.getMessage().length() > 0);
		}
	}

	@IsTest
	static void controller_withCustomPermission() {
		Account a = acct('acc-guid-1');
		Test.setMock(HttpCalloutMock.class, new ReceivablesSim());
		User u = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
		System.runAs(u) {
			PermissionSet ps = new PermissionSet(Name = 'T_OpenItems', Label = 'T OpenItems');
			insert ps;
			insert new SetupEntityAccess(ParentId = ps.Id, SetupEntityId = [SELECT Id FROM CustomPermission WHERE DeveloperName = 'cp_miFinancialOpenItems'].Id);
			insert new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps.Id);
		}
		Test.startTest();
		System.runAs(u) {
			System.assertEquals(true, Ctrl_FinancialOpenItems.hasAccess());
			Util_FinancialSystemReceivables.OpenItems r = Ctrl_FinancialOpenItems.getOpenItems(a.Id);
			System.assertEquals('OK', r.status, '' + r.message);
		}
		Test.stopTest();
	}
}
