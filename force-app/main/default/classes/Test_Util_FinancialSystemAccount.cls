@IsTest
public class Test_Util_FinancialSystemAccount {

	/** Imitates Exact: answers per entity and records every call as "METHOD entity". */
	public class ExactSim implements HttpCalloutMock {
		public List<String> calls = new List<String>();
		public List<String> bodies = new List<String>();
		public String matchResult = '{"d":{"results":[]}}';
		public String bankLookup = '{"d":{"results":[]}}';
		public String addressLookup = '{"d":{"results":[]}}';
		public String contactLookup = '{"d":{"results":[]}}';
		public String mandateLookup = '{"d":{"results":[]}}';
		// Exact refuses to delete a mandate that was used for a collection
		public Boolean mandateDeleteRefused = false;
		// Exact refuses to delete an address (e.g. in use)
		public Boolean addressDeleteRefused = false;
		// an Exact contact id that no longer exists: a PUT on it answers 404
		public String missingContact;
		private Integer seq = 0;

		public HttpResponse respond(HttpRequest req) {
			String ep = req.getEndpoint();
			String m = req.getMethod();
			String entity = ep.contains('DirectDebitMandates') ? 'Mandate'
				: ep.contains('BankAccounts') ? 'Bank'
				: ep.contains('Addresses') ? 'Address'
				: ep.contains('Contacts') ? 'Contact'
				: ep.contains('Accounts') ? 'Account' : 'Other';
			this.calls.add(m + ' ' + entity);
			this.bodies.add(m + ' ' + entity + ' ' + req.getBody());
			HttpResponse res = new HttpResponse();
			res.setHeader('X-RateLimit-Limit', '5000');
			res.setHeader('X-RateLimit-Remaining', '4000');
			res.setHeader('X-RateLimit-Minutely-Remaining', '50');
			if (m == 'PUT' && this.missingContact != null && ep.contains(this.missingContact)) {
				// what Exact answers for a contact id it does not have (acc, 2026-10-15)
				res.setStatusCode(403);
				res.setBody('{"error":{"code":"","message":{"lang":"","value":"Forbidden"}}}');
				return res;
			}
			if (m == 'PUT' && entity == 'Account' && this.missingContact != null && req.getBody().contains(this.missingContact)) {
				// Exact refuses an account whose main contact does not exist (Xajo / Van Lith, prod 2026-10-15)
				res.setStatusCode(500);
				res.setBody('{"error":{"code":"","message":{"lang":"","value":"Ongeldige referentie: Hoofdcontactpersoon"}}}');
				return res;
			}
			if (m == 'DELETE') {
				Boolean refused = (entity == 'Mandate' && this.mandateDeleteRefused) || (entity == 'Address' && this.addressDeleteRefused);
				res.setStatusCode(refused ? 400 : 204);
				if (refused) {
					res.setBody('{"error":{"code":"","message":{"lang":"","value":"Mandate in use"}}}');
				}
				return res;
			}
			if (m == 'PUT') {
				res.setStatusCode(204);
				return res;
			}
			res.setStatusCode(m == 'POST' ? 201 : 200);
			this.seq++;
			if (m == 'GET') {
				res.setBody(entity == 'Bank' ? this.bankLookup : entity == 'Address' ? this.addressLookup
					: entity == 'Contact' ? this.contactLookup : entity == 'Mandate' ? this.mandateLookup : this.matchResult);
			} else if (entity == 'Account') {
				res.setBody('{"d":{"ID":"acc-guid-1","Code":"             12345","MainContact":null}}');
			} else {
				res.setBody('{"d":{"ID":"' + entity.toLowerCase() + '-guid-' + this.seq + '"}}');
			}
			return res;
		}

		public String body(String call) {
			for (String b : this.bodies) {
				if (b.startsWith(call + ' ')) {
					return b;
				}
			}
			return null;
		}

		public Integer count(String call) {
			Integer n = 0;
			for (String c : this.calls) {
				if (c == call) {
					n++;
				}
			}
			return n;
		}
	}

	@TestSetup
	public static void setup() {
		Subscription25__Administration__c admin = Test_Data.createAdministration(false);
		admin.Subscription25__Synchronisation__c = 'Exact';
		admin.Acceptance_Environment_Available__c = true;
		Database.insert(admin, AccessLevel.SYSTEM_MODE);

		Account acc = Test_Data.createAccount('Sync Account', (String) null, 'B2B', false);
		acc.Reseller_Name__c = '1';
		Database.insert(acc, AccessLevel.SYSTEM_MODE);
		Contact con = Test_Data.createContact(acc.Id, 'Main', null, 'main@sync.test', true);
		Database.update(new Account(Id = acc.Id, Contact_person__c = con.Id), AccessLevel.SYSTEM_MODE);
	}

	public static Account account() {
		return [
			SELECT Id, Name, FinancialIdAccount__c, FinancialDebtorNumber__c, FinancialIdVisitingAddress__c, FinancialIdInvoiceAddress__c, FinancialIdShippingAddress__c,
				FinancialIdBankAccount__c, FinancialIdBankMandate__c, SyncToFinancialSystem__c, FinancialSyncState__c,
				FinancialSyncAttempts__c, FinancialSyncNextAttempt__c, FinancialSyncLastError__c, FinancialDebtorCheck__c,
				Contact_person__c, Reseller_Name__c, BillingStreet, BillingPostalCode, BillingCity, BillingCountryCode,
				InvoiceAddress__Street__s, ShippingStreet, Payment_Method_Contracts__c, FinancialSyncForce__c, FinancialSystemLastSyncDate__c
			FROM Account WHERE Name LIKE 'Sync Account%' WITH SYSTEM_MODE
		];
	}

	@IsTest
	static void newAccount_fullSync_storesIdsOnAccountAndRelation() {
		Account acc = account();
		ExactSim sim = new ExactSim();
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false).get(acc.Id);
		Test.stopTest();

		System.assert(r.success, String.join(r.messages, ' | ') + ' calls: ' + sim.calls);
		Account after = account();
		System.assertEquals('acc-guid-1', after.FinancialIdAccount__c);
		System.assertEquals('12345', after.FinancialDebtorNumber__c, 'Debtor number from the POST response (trimmed)');
		System.assertEquals(false, after.SyncToFinancialSystem__c, 'Flag cleared after success');
		System.assertNotEquals(null, after.FinancialSystemLastSyncDate__c, 'Last sync moment stamped');
		System.assertNotEquals(null, after.FinancialSyncState__c, 'Fingerprints stored');
		System.assertEquals(1, sim.count('GET Account'), 'Duplicate check for a new account: ' + sim.calls);
		System.assertEquals(1, sim.count('POST Account'), sim.calls);
		System.assertEquals(1, sim.count('POST Contact'), sim.calls);
		AccountContactRelation acr = [SELECT FinancialIdContact__c FROM AccountContactRelation WHERE AccountId = :acc.Id AND ContactId = :acc.Contact_person__c WITH SYSTEM_MODE];
		System.assert(acr.FinancialIdContact__c.startsWith('contact-guid-'), 'Exact contact id on the relation');
		System.assertEquals(1, sim.count('PUT Account'), 'Main contact set on the new Exact account: ' + sim.calls);
		if (after.InvoiceAddress__Street__s != after.BillingStreet) {
			System.assertNotEquals(null, after.FinancialIdInvoiceAddress__c, 'Invoice address created');
		}
		System.assertEquals(1, [SELECT COUNT() FROM Event_Log__c WHERE Context_Id__c = :acc.Id AND Action__c = 'sync2Exact'], 'One log per account');
	}

	@IsTest
	static void secondRun_withoutChanges_makesNoCalls() {
		Account acc = account();
		ExactSim first = new ExactSim();
		Test.setMock(HttpCalloutMock.class, first);
		Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false);

		ExactSim second = new ExactSim();
		Test.setMock(HttpCalloutMock.class, second);
		Test.startTest();
		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false).get(acc.Id);
		Test.stopTest();

		System.assert(r.success, String.join(r.messages, ' | '));
		System.assertEquals(new List<String>(), second.calls, 'Nothing changed, nothing sent');
	}

	private static void setDefaultAccountManager(String manager) {
		Subscription25__Administration__c admin = [SELECT Reseller__c FROM Subscription25__Administration__c LIMIT 1];
		List<Business_Entities__c> existing = [SELECT Id FROM Business_Entities__c WHERE Reseller__c = :admin.Reseller__c WITH SYSTEM_MODE];
		Business_Entities__c be = existing.isEmpty() ? new Business_Entities__c(Name = 'BE Test', Reseller__c = admin.Reseller__c) : existing[0];
		be.FinSysAccountManagerDefault__c = manager;
		Database.upsert(be, AccessLevel.SYSTEM_MODE);
	}

	@IsTest
	static void defaultAccountManager_isSentOnCreate() {
		setDefaultAccountManager('11111111-2222-3333-4444-555555555555');
		Account acc = account();
		ExactSim sim = new ExactSim();
		Test.setMock(HttpCalloutMock.class, sim);
		Test.startTest(); // after the DML above: callouts may not follow uncommitted work
		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false).get(acc.Id);
		Test.stopTest();
		System.assert(r.success, String.join(r.messages, ' | ') + ' ' + sim.calls);
		System.assert(sim.body('POST Account').contains('"AccountManager":"11111111-2222-3333-4444-555555555555"'), sim.bodies);
	}

	@IsTest
	static void defaultAccountManager_isOfferedAgainOnAnUnchangedAccount() {
		Account acc = account();
		Test.setMock(HttpCalloutMock.class, new ExactSim());
		Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false);

		setDefaultAccountManager('11111111-2222-3333-4444-555555555555');
		Database.update(new Account(Id = acc.Id, SyncToFinancialSystem__c = true), AccessLevel.SYSTEM_MODE); // flagged again, nothing else changed
		Util_FinancialSystem.entitiesByReseller = null; // the first sync cached the entities without the default
		ExactSim second = new ExactSim();
		Test.setMock(HttpCalloutMock.class, second);
		Test.startTest();
		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false).get(acc.Id);
		Test.stopTest();
		System.assert(r.success, String.join(r.messages, ' | ') + ' ' + second.calls);
		System.assertEquals(2, second.count('PUT Account'), 'The account + its main contact again: ' + second.calls);
		System.assert(second.body('PUT Account').contains('"AccountManager":"11111111-2222-3333-4444-555555555555"'), second.bodies);
	}

	@IsTest
	static void noDefaultAccountManager_isSentAsNull() {
		Account acc = account();
		ExactSim sim = new ExactSim();
		Test.setMock(HttpCalloutMock.class, sim);
		Test.startTest();
		Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false);
		Test.stopTest();
		System.assert(sim.body('POST Account').contains('"AccountManager":null'), sim.bodies);
	}

	@IsTest
	static void changedAccountName_onlyAccountIsSentAgain() {
		Account acc = account();
		Test.setMock(HttpCalloutMock.class, new ExactSim());
		Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false);
		Database.update(new Account(Id = acc.Id, Name = 'Sync Account B.V.'), AccessLevel.SYSTEM_MODE);

		ExactSim second = new ExactSim();
		Test.setMock(HttpCalloutMock.class, second);
		Test.startTest();
		Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false);
		Test.stopTest();

		// the account, and its main contact again (after an account PUT the real main contact in Exact is not assumed)
		System.assertEquals(new List<String>{ 'PUT Account', 'PUT Account' }, second.calls, 'Only the changed part');
	}

	@IsTest
	static void match_exactAccountLinkedToOtherAccount_isRefused() {
		Account other = Test_Data.createAccount('Other Account', (String) null, 'B2B', false);
		other.FinancialIdAccount__c = 'acc-guid-dup';
		Database.insert(other, AccessLevel.SYSTEM_MODE);
		Account acc = account();
		ExactSim sim = new ExactSim();
		sim.matchResult = '{"d":{"results":[{"ID":"acc-guid-dup","Code":"   999","Name":"Sync Account","MainContact":null}]}}';
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, true).get(acc.Id);
		Test.stopTest();

		System.assert(!r.success);
		System.assert(r.messages[0].contains('already linked'), r.messages[0]);
		Account after = account();
		System.assertEquals(null, after.FinancialIdAccount__c, 'Not linked');
		System.assertEquals(true, after.SyncToFinancialSystem__c, 'Stays flagged');
		System.assertEquals(1, after.FinancialSyncAttempts__c);
		System.assert(after.FinancialSyncNextAttempt__c > System.now(), 'Back-off');
		System.assertEquals(0, sim.count('POST Account'), 'No duplicate created');
	}

	private static ExactSim duplicateLinkSim() {
		Account other = Test_Data.createAccount('Other Account', (String) null, 'B2B', false);
		other.FinancialIdAccount__c = 'acc-guid-dup';
		Database.insert(other, AccessLevel.SYSTEM_MODE);
		ExactSim sim = new ExactSim();
		sim.matchResult = '{"d":{"results":[{"ID":"acc-guid-dup","Code":"   999","Name":"Sync Account","MainContact":null}]}}';
		return sim;
	}

	private static Integer alerts() {
		return Svc_FinancialSystemSyncAlert.notified.size() + Svc_FinancialSystemSyncAlert.casesCreated.size();
	}

	private static void presetFailures(Id accountId, Integer attempts, Integer hard, Boolean blocked) {
		Database.update(new Account(Id = accountId, SyncToFinancialSystem__c = true, FinancialSyncAttempts__c = attempts,
			FinancialSyncHardFailures__c = hard, FinancialSyncBlocked__c = blocked), AccessLevel.SYSTEM_MODE);
	}

	private static Account blockState() {
		return [SELECT Id, FinancialSyncBlocked__c, FinancialSyncHardFailures__c, FinancialSyncAttempts__c FROM Account
			WHERE Name = 'Sync Account' WITH SYSTEM_MODE LIMIT 1];
	}

	@IsTest
	static void dataError_belowLimit_countsWithoutAlert() {
		ExactSim sim = duplicateLinkSim();
		Account acc = account();
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false);
		Test.stopTest();

		Account after = blockState();
		System.assertEquals(1, after.FinancialSyncHardFailures__c);
		System.assertEquals(false, after.FinancialSyncBlocked__c);
		System.assertEquals(0, alerts(), 'The block is the only alert moment');
	}

	@IsTest
	static void dataError_thirdTime_blocksAndAlertsOwner() {
		ExactSim sim = duplicateLinkSim();
		Account acc = account();
		presetFailures(acc.Id, 2, 2, false);
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false);
		Test.stopTest();

		Account after = blockState();
		System.assertEquals(true, after.FinancialSyncBlocked__c);
		System.assertEquals(1, Svc_FinancialSystemSyncAlert.notified.size(), 'Owner (test user = active person) notified');
		Integer logged = 0;
		for (Event_Log__c log : [SELECT Message__c FROM Event_Log__c WHERE Action__c = 'sync2Exact' WITH SYSTEM_MODE]) {
			logged += log.Message__c.contains('Sync stopped; owner notified') ? 1 : 0;
		}
		System.assertEquals(1, logged, 'Alert outcome written to the sync log');
	}

	@IsTest
	static void alreadyBlocked_failsAgainViaButton_noSecondAlert() {
		ExactSim sim = duplicateLinkSim();
		Account acc = account();
		presetFailures(acc.Id, 4, 3, true);
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false);
		Test.stopTest();

		System.assertEquals(true, blockState().FinancialSyncBlocked__c);
		System.assertEquals(0, alerts());
	}

	@IsTest
	static void blocked_reflaggedByDataChange_startsCountingAgain() {
		ExactSim sim = duplicateLinkSim();
		Account acc = account();
		presetFailures(acc.Id, 0, 3, true);
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, true);
		Test.stopTest();

		Account after = blockState();
		System.assertEquals(1, after.FinancialSyncHardFailures__c, 'Fresh start after rbb_Account reset the attempts');
		System.assertEquals(false, after.FinancialSyncBlocked__c);
	}

	@IsTest
	static void success_liftsBlock() {
		Account acc = account();
		presetFailures(acc.Id, 4, 3, true);
		Test.setMock(HttpCalloutMock.class, new ExactSim());

		Test.startTest();
		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false).get(acc.Id);
		Test.stopTest();

		System.assert(r.success, r.messages + '');
		Account after = blockState();
		System.assertEquals(false, after.FinancialSyncBlocked__c);
		System.assertEquals(0, after.FinancialSyncHardFailures__c);
	}

	@IsTest
	static void technicalError_neverCountsOrBlocks() {
		Account acc = account();
		presetFailures(acc.Id, 2, 2, false);
		Test.setMock(HttpCalloutMock.class, new ForbiddenSim());

		Test.startTest();
		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false).get(acc.Id);
		Test.stopTest();

		System.assert(!r.success);
		Account after = blockState();
		System.assertEquals(2, after.FinancialSyncHardFailures__c, 'HTTP 403 is technical');
		System.assertEquals(false, after.FinancialSyncBlocked__c);
		System.assertEquals(0, alerts(), 'No alert, no case');
	}

	@IsTest
	static void blocked_automaticFlagKeepsBlock_explicitFlagLiftsIt() {
		Account acc = account();
		presetFailures(acc.Id, 4, 3, true);

		Util_FinancialSystemAccount.flagAccounts(new Set<Id>{ acc.Id });
		Account after = blockState();
		System.assertEquals(true, after.FinancialSyncBlocked__c, 'Order / contact sync queueing does not restart it');
		System.assertEquals(4, after.FinancialSyncAttempts__c);
		System.assert(!new Batch_FinancialSystemAccountSync().startBatch(null).iterator().hasNext(), 'Batch skips it');

		Util_FinancialSystemAccount.flagAccounts(new Set<Id>{ acc.Id }, true);
		after = blockState();
		System.assertEquals(false, after.FinancialSyncBlocked__c, 'Button / action lifts the block');
		System.assertEquals(0, after.FinancialSyncHardFailures__c);
		System.assert(new Batch_FinancialSystemAccountSync().startBatch(null).iterator().hasNext());
	}

	/** Exact refuses everything with 403 (e.g. an Exact id of another division). */
	public class ForbiddenSim implements HttpCalloutMock {
		public HttpResponse respond(HttpRequest req) {
			HttpResponse res = new HttpResponse();
			res.setStatusCode(403);
			res.setBody('{"error":{"code":"","message":{"lang":"","value":"Forbidden"}}}');
			return res;
		}
	}

	@IsTest
	static void match_existingExactAccount_isLinkedAndUpdated() {
		Account acc = account();
		ExactSim sim = new ExactSim();
		sim.matchResult = '{"d":{"results":[{"ID":"acc-guid-found","Code":"   777","Name":"Sync Account","MainContact":null}]}}';
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, true);
		Test.stopTest();

		Account after = account();
		System.assertEquals('acc-guid-found', after.FinancialIdAccount__c);
		System.assertEquals('777', after.FinancialDebtorNumber__c.trim());
		System.assertEquals(0, sim.count('POST Account'), 'Existing Exact account reused: ' + sim.calls);
		System.assert(sim.count('PUT Account') >= 1, sim.calls);
	}

	@IsTest
	static void noCapacity_postponesWithoutAttempt() {
		Subscription25__Administration__c admin = [SELECT Id FROM Subscription25__Administration__c WITH SYSTEM_MODE LIMIT 1];
		Database.update(new Subscription25__Administration__c(Id = admin.Id, Daily_Limit__c = 1000, FinancialRateLimitRemaining__c = 100,
			FinancialRateLimitResetOn__c = System.now().addHours(1), FinancialRateLimitMaxPercentage__c = 90), AccessLevel.SYSTEM_MODE);
		Account acc = account();
		Database.update(new Account(Id = acc.Id, SyncToFinancialSystem__c = true), AccessLevel.SYSTEM_MODE);
		ExactSim sim = new ExactSim();
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, true).get(acc.Id);
		Test.stopTest();

		System.assert(r.postponed, r.messages + '');
		System.assertEquals(new List<String>(), sim.calls, '900 of 1000 used: batch budget exhausted');
		Account after = account();
		System.assertEquals(true, after.SyncToFinancialSystem__c);
		System.assert(after.FinancialSyncAttempts__c == null || after.FinancialSyncAttempts__c == 0, 'Postponing is not a failed attempt');
	}

	@IsTest
	static void validationError_countsAttempt() {
		Account acc = account();
		Database.update(new Account(Id = acc.Id, InvoiceAddress__Street__s = null, InvoiceAddress__City__s = null), AccessLevel.SYSTEM_MODE);
		ExactSim sim = new ExactSim();
		Test.setMock(HttpCalloutMock.class, sim);

		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, true).get(acc.Id);

		Account after = account();
		if (!FeatureManagement.checkPermission('cp_miIntegrationSkipDataCheck') && after.InvoiceAddress__Street__s == null) {
			System.assert(!r.success);
			System.assertEquals(1, after.FinancialSyncAttempts__c);
			System.assertEquals(0, sim.calls.size(), 'No callouts for an invalid account');
		}
	}

	@IsTest
	static void batch_syncsFlaggedAccounts() {
		Account acc = account();
		Database.update(new Account(Id = acc.Id, SyncToFinancialSystem__c = true), AccessLevel.SYSTEM_MODE);
		Database.insert(new Subscription25__Schedulable_Class__c(Name = 'Batch_FinancialSystemAccountSync', Subscription25__Unique_Name__c = 'Batch_FinancialSystemAccountSync'), AccessLevel.SYSTEM_MODE);
		Test.setMock(HttpCalloutMock.class, new ExactSim());

		Test.startTest();
		Batch_FinancialSystemAccountSync batch = new Batch_FinancialSystemAccountSync();
		batch.setDispatcher(null);
		System.assertEquals(5, batch.getBatchSize());
		Database.executeBatch(batch);
		Test.stopTest();

		Account after = account();
		List<Event_Log__c> logs = [SELECT Result_Status__c, Message__c FROM Event_Log__c WHERE Context_Id__c = :acc.Id];
		List<Subscription25__Cron_Log__c> cron = [SELECT Subscription25__Status__c, Subscription25__Log__c, Subscription25__Total_Record_Count__c, Subscription25__Total_Error_Count__c FROM Subscription25__Cron_Log__c];
		System.assertEquals('acc-guid-1', after.FinancialIdAccount__c, 'flag=' + after.SyncToFinancialSystem__c + ' err=' + after.FinancialSyncLastError__c + ' logs=' + logs + ' cronlogs=' + cron);
		System.assertEquals(false, after.SyncToFinancialSystem__c);
	}

	@IsTest
	static void invocable_flagsOrSyncsNow() {
		Account acc = account();
		Inv_FinancialSystemAccount.Request flagReq = new Inv_FinancialSystemAccount.Request();
		flagReq.accountId = acc.Id;
		List<Inv_FinancialSystemAccount.Response> flagged = Inv_FinancialSystemAccount.syncAccounts(new List<Inv_FinancialSystemAccount.Request>{ flagReq });
		System.assert(flagged[0].success);
		System.assertEquals(true, account().SyncToFinancialSystem__c, 'Flagged for the batch');

		Test.setMock(HttpCalloutMock.class, new ExactSim());
		Inv_FinancialSystemAccount.Request nowReq = new Inv_FinancialSystemAccount.Request();
		nowReq.accountId = acc.Id;
		nowReq.syncNow = true;
		Test.startTest();
		List<Inv_FinancialSystemAccount.Response> synced = Inv_FinancialSystemAccount.syncAccounts(new List<Inv_FinancialSystemAccount.Request>{ nowReq });
		Test.stopTest();
		System.assert(synced[0].success, synced[0].message);
		System.assertEquals(false, account().SyncToFinancialSystem__c);
	}

	@IsTest
	static void directDebitWithoutBankAccount_syncsAccount_softWarning() {
		Account acc = account();
		Database.update(new Account(Id = acc.Id, Payment_Method_Contracts__c = 'I8', Bank_Account_Number__c = null, Bank_Account__c = null,
			FinancialSyncForce__c = true), AccessLevel.SYSTEM_MODE);
		ExactSim sim = new ExactSim();
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false).get(acc.Id);
		Test.stopTest();

		Account after = account();
		System.assertEquals('acc-guid-1', after.FinancialIdAccount__c, 'Account is in Exact despite the missing bank account');
		if (!FeatureManagement.checkPermission('cp_miIntegrationSkipDataCheck')) {
			System.assert(!r.success);
			System.assert(String.join(r.messages, ' ').contains('bank account is not filled in'), r.messages + '');
			System.assertEquals(true, after.SyncToFinancialSystem__c, 'Stays flagged until the bank account is filled in');
			System.assertEquals(false, after.FinancialSyncForce__c, 'Soft warning only: the account is in Exact, orders / invoices need not wait');
			System.assertEquals(null, after.FinancialSystemLastSyncDate__c, 'Not a full success');
			System.assertEquals(0, Svc_FinancialSystemSyncAlert.notified.size() + Svc_FinancialSystemSyncAlert.casesCreated.size(), 'Soft: never alerts');
		}
		System.assertEquals(0, sim.count('POST Bank') + sim.count('POST Mandate'), sim.calls);
	}

	@IsTest
	static void requiresBankDetails_ukDirectDebitExempt() {
		for (String method : Util_System.requireBankDetails) {
			System.assertEquals(false, Util_FinancialSystemAccount.requiresBankDetails(new Account(Reseller_Name__c = '6', Payment_Method_Contracts__c = method)), 'UK ' + method);
			System.assertEquals(true, Util_FinancialSystemAccount.requiresBankDetails(new Account(Reseller_Name__c = '1', Payment_Method_Contracts__c = method)), 'NL ' + method);
		}
	}

	@IsTest
	static void backoff_growsAndParks() {
		Datetime now = System.now();
		System.assert(Util_FinancialSystem.nextAttempt(1) <= now.addMinutes(16));
		System.assert(Util_FinancialSystem.nextAttempt(3) >= now.addMinutes(59));
		System.assert(Util_FinancialSystem.nextAttempt(7) <= now.addHours(25));
		System.assert(Util_FinancialSystem.nextAttempt(Util_FinancialSystemAccount.MAX_ATTEMPTS) >= now.addDays(6), 'Parked');
	}

	@IsTest
	static void state_unreadable_meansFullResync() {
		System.assertEquals(new Map<String, String>(), Util_FinancialSystemAccount.readState('not json'));
		System.assertEquals(new Map<String, String>(), Util_FinancialSystemAccount.readState(null));
	}

	/** Account synchronised once (ids + fingerprints stored), plus a second contact on it. */
	public static Contact syncedAccountWithSecondContact() {
		Account acc = account();
		Test.setMock(HttpCalloutMock.class, new ExactSim());
		Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false);
		Contact second = Test_Data.createContact(acc.Id, 'Second', null, 'second@sync.test', true);
		Database.update(new Account(Id = acc.Id, SyncToFinancialSystem__c = false), AccessLevel.SYSTEM_MODE);
		return second;
	}

	public static AccountContactRelation relation(Id contactId) {
		return [
			SELECT Id, Sync_To_Financial_System__c, FinancialIdContact__c FROM AccountContactRelation
			WHERE ContactId = :contactId AND Account.Name LIKE 'Sync Account%' WITH SYSTEM_MODE
		];
	}

	@IsTest
	static void contactStep_relationWithExactId_isPutWithoutAccountSync() {
		Contact second = syncedAccountWithSecondContact();
		AccountContactRelation acr = relation(second.Id);
		Database.update(new AccountContactRelation(Id = acr.Id, FinancialIdContact__c = 'con-guid-second', Sync_To_Financial_System__c = true), AccessLevel.SYSTEM_MODE);
		Database.update(new Contact(Id = second.Id, LastName = 'Renamed'), AccessLevel.SYSTEM_MODE);
		Database.update(new Account(Id = account().Id, SyncToFinancialSystem__c = false), AccessLevel.SYSTEM_MODE);

		ExactSim sim = new ExactSim();
		Test.setMock(HttpCalloutMock.class, sim);
		Test.startTest();
		Util_FinancialSystemAccount.syncFlaggedContacts(new Set<Id>{ acr.Id }, true);
		Test.stopTest();

		System.assertEquals(new List<String>{ 'PUT Contact' }, sim.calls, 'Only the contact is sent');
		System.assert(sim.body('PUT Contact').contains('Renamed'), sim.bodies);
		System.assertEquals(false, relation(second.Id).Sync_To_Financial_System__c, 'Relation flag cleared');
		System.assertEquals(false, account().SyncToFinancialSystem__c, 'No account sync needed');
		System.assert(account().FinancialSyncState__c.contains('contact:' + second.Id), 'Contact fingerprint stored on the account');
	}

	@IsTest
	static void contactStep_unchangedContact_noCall() {
		// the main contact was sent by the account sync: its fingerprint is in the account state
		syncedAccountWithSecondContact();
		Account acc = account();
		AccountContactRelation acr = relation(acc.Contact_person__c);
		System.assertNotEquals(null, acr.FinancialIdContact__c);
		Database.update(new AccountContactRelation(Id = acr.Id, Sync_To_Financial_System__c = true), AccessLevel.SYSTEM_MODE);

		ExactSim sim = new ExactSim();
		Test.setMock(HttpCalloutMock.class, sim);
		Test.startTest();
		Util_FinancialSystemAccount.syncFlaggedContacts(new Set<Id>{ acr.Id }, true);
		Test.stopTest();
		System.assertEquals(new List<String>(), sim.calls, 'Fingerprint unchanged');
		System.assertEquals(false, relation(acc.Contact_person__c).Sync_To_Financial_System__c);
	}

	@IsTest
	static void contactStep_noExactId_withShippingRole_flagsAccount() {
		Contact second = syncedAccountWithSecondContact();
		AccountContactRelation acr = relation(second.Id);
		Database.update(new AccountContactRelation(Id = acr.Id, Roles = 'Shipping'), AccessLevel.SYSTEM_MODE);
		Database.update(new AccountContactRelation(Id = acr.Id, Sync_To_Financial_System__c = true), AccessLevel.SYSTEM_MODE);
		Database.update(new Account(Id = account().Id, SyncToFinancialSystem__c = false), AccessLevel.SYSTEM_MODE);

		ExactSim sim = new ExactSim();
		Test.setMock(HttpCalloutMock.class, sim);
		Test.startTest();
		Util_FinancialSystemAccount.syncFlaggedContacts(new Set<Id>{ acr.Id }, true);
		Test.stopTest();
		System.assertEquals(new List<String>(), sim.calls);
		System.assertEquals(true, account().SyncToFinancialSystem__c, 'The account sync creates the contact and links it to the address');
		System.assertEquals(true, relation(second.Id).Sync_To_Financial_System__c, 'Left to the account sync');
	}

	@IsTest
	static void contactStep_noExactId_noRole_isCleared() {
		Contact second = syncedAccountWithSecondContact();
		AccountContactRelation acr = relation(second.Id);
		Database.update(new AccountContactRelation(Id = acr.Id, Roles = null, Sync_To_Financial_System__c = true), AccessLevel.SYSTEM_MODE);
		Database.update(new Account(Id = account().Id, SyncToFinancialSystem__c = false), AccessLevel.SYSTEM_MODE);

		Test.startTest();
		Util_FinancialSystemAccount.syncFlaggedContacts(new Set<Id>{ acr.Id }, true);
		Test.stopTest();
		System.assertEquals(false, relation(second.Id).Sync_To_Financial_System__c);
		System.assertEquals(false, account().SyncToFinancialSystem__c, 'Not relevant for Exact');
	}

	@IsTest
	static void contactStep_roleRemoved_retiresExactContact() {
		Contact second = syncedAccountWithSecondContact();
		AccountContactRelation acr = relation(second.Id);
		Database.update(new AccountContactRelation(Id = acr.Id, FinancialIdContact__c = 'con-guid-second', Roles = null, Sync_To_Financial_System__c = true), AccessLevel.SYSTEM_MODE);
		Database.update(new Account(Id = account().Id, SyncToFinancialSystem__c = false), AccessLevel.SYSTEM_MODE);

		ExactSim sim = new ExactSim();
		Test.setMock(HttpCalloutMock.class, sim);
		Test.startTest();
		Util_FinancialSystemAccount.syncFlaggedContacts(new Set<Id>{ acr.Id }, true);
		Test.stopTest();

		String body = sim.body('PUT Contact');
		System.assertNotEquals(null, body, sim.calls);
		System.assert(body.contains(Util_FinancialSystemAccount.DO_NOT_USE.trim()), body);
		System.assert(body.contains('"Email":""'), 'Email cleared: ' + body);
		System.assert(body.contains('"IsMailingExcluded":true'), body);
		System.assert(body.contains('"EndDate":"' + Datetime.now().formatGmt('yyyy-MM-dd')), 'Ended today (inactive): ' + body);
		System.assertEquals(false, relation(second.Id).Sync_To_Financial_System__c);
		System.assert(account().FinancialSyncState__c.contains(Util_FinancialSystemAccount.STATE_RETIRED), 'Retired state stored');
	}

	@IsTest
	static void contactStep_roleBack_restoresExactContact() {
		Contact second = syncedAccountWithSecondContact();
		AccountContactRelation acr = relation(second.Id);
		Account acc = account();
		Map<String, Object> state = (Map<String, Object>) JSON.deserializeUntyped(acc.FinancialSyncState__c);
		state.put('contact:' + second.Id, Util_FinancialSystemAccount.STATE_RETIRED + 'old');
		Database.update(new Account(Id = acc.Id, FinancialSyncState__c = JSON.serialize(state), SyncToFinancialSystem__c = false), AccessLevel.SYSTEM_MODE);
		Database.update(new AccountContactRelation(Id = acr.Id, FinancialIdContact__c = 'con-guid-second', Roles = 'Digital', Sync_To_Financial_System__c = true), AccessLevel.SYSTEM_MODE);
		Database.update(new Account(Id = acc.Id, SyncToFinancialSystem__c = false), AccessLevel.SYSTEM_MODE);

		ExactSim sim = new ExactSim();
		Test.setMock(HttpCalloutMock.class, sim);
		Test.startTest();
		Util_FinancialSystemAccount.syncFlaggedContacts(new Set<Id>{ acr.Id }, true);
		Test.stopTest();

		String body = sim.body('PUT Contact');
		System.assertNotEquals(null, body, sim.calls);
		System.assert(!body.contains(Util_FinancialSystemAccount.DO_NOT_USE.trim()), body);
		System.assert(body.contains('"EndDate":null') && body.contains('"IsMailingExcluded":false'), 'Reactivated: ' + body);
		System.assert(body.contains('second@sync.test'), 'Email back: ' + body);
	}

	@IsTest
	static void contactRequest_alreadyRetired_keepsEndDate() {
		Contact con = new Contact(FirstName = 'A', LastName = 'B', Email = 'a@b.test');
		AccountContactRelation acr = new AccountContactRelation(Roles = null);
		acr.Contact = con;
		Util_FinancialSystemAccount.ContactRequest first = new Util_FinancialSystemAccount.ContactRequest('acc', acr, true, 'plainhash');
		Util_FinancialSystemAccount.ContactRequest again = new Util_FinancialSystemAccount.ContactRequest('acc', acr, true, first.fingerprint);
		System.assert(first.body.contains('EndDate'), first.body);
		System.assert(!again.body.contains('EndDate'), 'A change of a retired contact does not move its end date: ' + again.body);
		System.assertEquals(first.fingerprint, again.fingerprint);
		Util_FinancialSystemAccount.ContactRequest active = new Util_FinancialSystemAccount.ContactRequest('acc', acr, false, null);
		System.assert(!active.body.contains('EndDate') && !active.body.contains('IsMailingExcluded'), 'Active contact body unchanged: ' + active.body);
	}

	@IsTest
	static void contactBatch_runsTheContactStep() {
		Contact second = syncedAccountWithSecondContact();
		AccountContactRelation acr = relation(second.Id);
		Database.update(new AccountContactRelation(Id = acr.Id, FinancialIdContact__c = 'con-guid-second', Sync_To_Financial_System__c = true), AccessLevel.SYSTEM_MODE);
		Database.update(new Contact(Id = second.Id, LastName = 'Batch'), AccessLevel.SYSTEM_MODE);
		Database.update(new Account(Id = account().Id, SyncToFinancialSystem__c = false), AccessLevel.SYSTEM_MODE);
		insert new Subscription25__Schedulable_Class__c(Name = 'Batch_FinancialSystemContactSync', Subscription25__Unique_Name__c = 'Batch_FinancialSystemContactSync');

		Test.setMock(HttpCalloutMock.class, new ExactSim());
		Test.startTest();
		Batch_FinancialSystemContactSync batch = new Batch_FinancialSystemContactSync();
		batch.setDispatcher(null);
		System.assertEquals(25, batch.getBatchSize());
		Database.executeBatch(batch);
		Test.stopTest();
		System.assertEquals(false, relation(second.Id).Sync_To_Financial_System__c);
	}

	@IsTest
	static void accountSync_alsoSendsFlaggedRelationOutsideTheRoles() {
		Contact second = syncedAccountWithSecondContact();
		AccountContactRelation acr = relation(second.Id);
		Database.update(new AccountContactRelation(Id = acr.Id, FinancialIdContact__c = 'con-guid-second', Sync_To_Financial_System__c = true), AccessLevel.SYSTEM_MODE);
		Database.update(new Contact(Id = second.Id, LastName = 'Changed'), AccessLevel.SYSTEM_MODE);

		ExactSim sim = new ExactSim();
		Test.setMock(HttpCalloutMock.class, sim);
		Test.startTest();
		Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ account().Id }, true);
		Test.stopTest();
		System.assertEquals(1, sim.count('PUT Contact'), sim.calls);
		System.assert(sim.body('PUT Contact').contains('con-guid-second') || sim.body('PUT Contact').contains('Changed'), sim.bodies);
		System.assertEquals(false, relation(second.Id).Sync_To_Financial_System__c);
	}

	/** The invoice contact is the Exact main contact: no separate invoice address, the visit address carries that contact. */
	@IsTest
	static void invoiceAddress_notSupplied_otherInvoiceContact_visitAddressGetsThatContact() {
		Account acc = account();
		Contact billing = Test_Data.createContact(acc.Id, 'Billing', null, 'billing@sync.test', true);
		Database.update(new Account(Id = acc.Id, Contact_Billing__c = billing.Id,
			InvoiceAddress__Street__s = null, InvoiceAddress__PostalCode__s = null, InvoiceAddress__City__s = null), AccessLevel.SYSTEM_MODE);
		acc = account();

		ExactSim sim = new ExactSim();
		Test.setMock(HttpCalloutMock.class, sim);
		Test.startTest();
		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false).get(acc.Id);
		Test.stopTest();

		System.assert(r.success, String.join(r.messages, ' | ') + ' ' + sim.calls);
		Integer visit = 0;
		Integer invoice = 0;
		for (String b : sim.bodies) {
			if (b.startsWith('POST Address ')) {
				visit += b.contains('"Type":1') ? 1 : 0;
				invoice += b.contains('"Type":3') ? 1 : 0;
			}
		}
		System.assertEquals(1, visit, 'Visit address created: ' + sim.bodies);
		System.assertEquals(0, invoice, 'No invoice address (the invoice contact is the main contact): ' + sim.bodies);
		System.assertNotEquals(null, account().FinancialIdVisitingAddress__c);
		System.assertEquals(null, account().FinancialIdInvoiceAddress__c);
	}

	/** Another shipping contact: a delivery address with the establishment address + that contact. */
	@IsTest
	static void shippingAddress_notSupplied_otherShippingContact_deliveryAddressWithEstablishmentAddress() {
		Account acc = account();
		Contact shipping = Test_Data.createContact(acc.Id, 'Shipping', null, 'shipping@sync.test', true);
		Database.update(new Account(Id = acc.Id, Contact_Shipping__c = shipping.Id, useShippingAddress__c = false), AccessLevel.SYSTEM_MODE);

		ExactSim sim = new ExactSim();
		Test.setMock(HttpCalloutMock.class, sim);
		Test.startTest();
		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false).get(acc.Id);
		Test.stopTest();

		System.assert(r.success, String.join(r.messages, ' | ') + ' ' + sim.calls);
		String body = null;
		for (String b : sim.bodies) {
			if (b.startsWith('POST Address ') && b.contains('"Type":4')) {
				body = b;
			}
		}
		System.assertNotEquals(null, body, 'Delivery address created: ' + sim.bodies);
		System.assert(body.contains(acc.BillingStreet), 'Establishment address used: ' + body);
		System.assertNotEquals(null, account().FinancialIdShippingAddress__c);
	}

	/** In Exact with an invoice address created earlier; now address and contact equal the establishment again. */
	private static Account accountWithUnneededInvoiceAddress() {
		Account acc = account();
		Database.update(new Account(Id = acc.Id, FinancialIdAccount__c = 'acc-guid-1', FinancialDebtorNumber__c = '12345', FinancialDebtorCheck__c = true,
			FinancialIdInvoiceAddress__c = 'address-guid-old', Contact_Billing__c = acc.Contact_person__c,
			InvoiceAddress__Street__s = acc.BillingStreet, InvoiceAddress__PostalCode__s = acc.BillingPostalCode,
			InvoiceAddress__City__s = acc.BillingCity, InvoiceAddress__CountryCode__s = acc.BillingCountryCode), AccessLevel.SYSTEM_MODE);
		return acc;
	}

	@IsTest
	static void invoiceAddress_existing_notNeededAnyMore_isKeptUpToDate() {
		Account acc = accountWithUnneededInvoiceAddress();

		ExactSim sim = new ExactSim();
		Test.setMock(HttpCalloutMock.class, sim);
		Test.startTest();
		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false).get(acc.Id);
		Test.stopTest();
		System.assert(r.success, String.join(r.messages, ' | ') + ' ' + sim.calls);
		System.assertEquals(0, sim.count('DELETE Address'), 'An Exact address is never deleted: ' + sim.calls);
		System.assertNotEquals(null, account().FinancialIdInvoiceAddress__c, 'Id kept');
		System.assert(account().FinancialSyncState__c.contains('"invoice"'), 'Kept up to date (establishment address + main contact)');
	}

	@IsTest
	static void invoiceAddress_useFlagOff_invoiceRoleToMainContact_isKept() {
		// different invoice address switched off (rbb_Account copies the establishment address) and the invoice role
		// moved to the main contact: nothing left that Exact's default does not cover
		Account acc = account();
		Database.update(new Account(Id = acc.Id, FinancialIdAccount__c = 'acc-guid-1', FinancialDebtorNumber__c = '12345', FinancialDebtorCheck__c = true,
			FinancialIdInvoiceAddress__c = 'address-guid-old', Contact_Billing__c = acc.Contact_person__c, useInvoiceAddress__c = false), AccessLevel.SYSTEM_MODE);

		ExactSim sim = new ExactSim();
		Test.setMock(HttpCalloutMock.class, sim);
		Test.startTest();
		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false).get(acc.Id);
		Test.stopTest();
		System.assert(r.success, String.join(r.messages, ' | ') + ' ' + sim.calls);
		System.assertEquals(0, sim.count('DELETE Address'), sim.calls);
		System.assertEquals('address-guid-old', account().FinancialIdInvoiceAddress__c);
	}

	@IsTest
	static void invoiceAddress_notNeeded_isNeverDeleted_keptAsEstablishmentAddress() {
		Account acc = accountWithUnneededInvoiceAddress();

		ExactSim sim = new ExactSim();
		Test.setMock(HttpCalloutMock.class, sim);
		Test.startTest();
		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false).get(acc.Id);
		System.assert(r.success, String.join(r.messages, ' | ') + ' ' + sim.calls);
		System.assertEquals(0, sim.count('DELETE Address'), sim.calls);
		System.assert(sim.body('PUT Address').contains(acc.BillingStreet), 'Set to the establishment address + main contact: ' + sim.body('PUT Address'));
		System.assertEquals('address-guid-old', account().FinancialIdInvoiceAddress__c, 'Kept');

		// next sync: nothing sent while address and contact stay the same
		Database.update(new Account(Id = acc.Id, Name = 'Sync Account renamed'), AccessLevel.SYSTEM_MODE);
		ExactSim second = new ExactSim();
		Test.setMock(HttpCalloutMock.class, second);
		Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false);
		Test.stopTest();
		System.assertEquals(0, second.count('DELETE Address') + second.count('PUT Address'), second.calls);
	}

	@IsTest
	static void shippingAddress_useFlagOff_otherStreet_isNotSent() {
		Account acc = account();
		Database.update(new Account(Id = acc.Id, useShippingAddress__c = false, ShippingStreet = 'Elders 1', ShippingPostalCode = '1234 AB',
			ShippingCity = 'Ergens', ShippingCountryCode = 'NL'), AccessLevel.SYSTEM_MODE);
		Account loaded = [SELECT useShippingAddress__c, ShippingStreet, ShippingCity FROM Account WHERE Id = :acc.Id WITH SYSTEM_MODE];
		System.assertEquals(false, Util_FinancialSystemAccount.hasShippingAddress(loaded), 'Use flag off: the establishment address applies');
		loaded.useShippingAddress__c = true;
		System.assertEquals(String.isNotBlank(loaded.ShippingStreet) && String.isNotBlank(loaded.ShippingCity),
			Util_FinancialSystemAccount.hasShippingAddress(loaded));
	}

	@IsTest
	static void nameSuffix_sameNameOtherEmail() {
		// the invoice contact is the Exact main contact (never renamed); the Main-role contact gets " (m)"
		Id exactMainId = '003000000000002AAA';
		Id mainRoleId = '003000000000001AAA';
		Id shippingId = '003000000000003AAA';
		Map<Id, Contact> contacts = new Map<Id, Contact>{
			mainRoleId => new Contact(FirstName = 'Jan', LastName = 'Jansen', Email = 'jan@a.test'),
			exactMainId => new Contact(FirstName = 'jan', LastName = 'Jansen ', Email = 'factuur@a.test'),
			shippingId => new Contact(FirstName = 'Jan', LastName = 'Jansen', Email = 'magazijn@a.test')
		};
		System.assertEquals('', Util_FinancialSystemAccount.nameSuffix(exactMainId, exactMainId, mainRoleId, shippingId, contacts), 'Exact main never renamed');
		System.assertEquals(' (m)', Util_FinancialSystemAccount.nameSuffix(mainRoleId, exactMainId, mainRoleId, shippingId, contacts));
		System.assertEquals(' (s)', Util_FinancialSystemAccount.nameSuffix(shippingId, exactMainId, mainRoleId, shippingId, contacts));
		System.assertEquals(' (m)', Util_FinancialSystemAccount.nameSuffix(mainRoleId, exactMainId, mainRoleId, mainRoleId, contacts), 'Main + shipping contact');
		// the Main-role contact is the Exact main contact (no invoice contact): nobody is renamed but the shipping contact
		System.assertEquals('', Util_FinancialSystemAccount.nameSuffix(mainRoleId, mainRoleId, mainRoleId, shippingId, contacts));
		System.assertEquals(' (s)', Util_FinancialSystemAccount.nameSuffix(shippingId, mainRoleId, mainRoleId, shippingId, contacts));
		// shipping only clashes with the Main-role contact
		contacts.get(exactMainId).LastName = 'Pietersen';
		System.assertEquals('', Util_FinancialSystemAccount.nameSuffix(mainRoleId, exactMainId, mainRoleId, shippingId, contacts));
		System.assertEquals(' (s)', Util_FinancialSystemAccount.nameSuffix(shippingId, exactMainId, mainRoleId, shippingId, contacts));
		// same name and same email: no suffix
		contacts.get(exactMainId).LastName = 'Jansen';
		contacts.get(mainRoleId).Email = 'FACTUUR@a.test';
		System.assertEquals('', Util_FinancialSystemAccount.nameSuffix(mainRoleId, exactMainId, mainRoleId, shippingId, contacts));
		System.assertEquals('jan jansen', Util_FinancialSystemAccount.nameKey('Jan', 'Jansen (i)'));
		System.assertEquals('jan jansen', Util_FinancialSystemAccount.nameKey('Jan', 'Jansen (m)'));
		System.assertEquals('jan jansen', Util_FinancialSystemAccount.nameKey('Jan', 'Jansen (DO NOT USE)'));
	}

	@IsTest
	static void exactContact_longNames_cutToExactLengths_suffixStaysVisible() {
		Contact con = new Contact(FirstName = 'F'.repeat(40), MiddleName = 'M'.repeat(40), LastName = 'L'.repeat(80));
		Map<String, Object> plain = (Map<String, Object>) JSON.deserializeUntyped(JSON.serialize(new Util_FinancialSystemAccount.ExactContact('acc', con)));
		System.assertEquals(50, ((String) plain.get('LastName')).length());
		System.assertEquals(30, ((String) plain.get('MiddleName')).length());
		System.assertEquals(40, ((String) plain.get('FirstName')).length());
		Map<String, Object> suffixed = (Map<String, Object>) JSON.deserializeUntyped(JSON.serialize(new Util_FinancialSystemAccount.ExactContact('acc', con, ' (i)')));
		String last = (String) suffixed.get('LastName');
		System.assertEquals(50, last.length());
		System.assert(last.endsWith(' (i)'), last);

		AccountContactRelation acr = new AccountContactRelation(Contact = con);
		Map<String, Object> retired = (Map<String, Object>) JSON.deserializeUntyped(new Util_FinancialSystemAccount.ContactRequest('acc', acr, true, null).body);
		last = (String) retired.get('LastName');
		System.assertEquals(50, last.length());
		System.assert(last.endsWith(' (DO NOT USE)'), last);
		System.assertEquals('Jansen (s)', Util_FinancialSystemAccount.exactLastName('Jansen', ' (s)'), 'Short names untouched');
	}

	@IsTest
	static void accountSync_mainRoleContactWithInvoiceName_getsSuffixInExact() {
		Account acc = account();
		Contact billing = Test_Data.createContact(acc.Id, 'Main', null, 'invoice@sync.test', true);
		Database.update(new Account(Id = acc.Id, Contact_Billing__c = billing.Id), AccessLevel.SYSTEM_MODE);

		ExactSim sim = new ExactSim();
		Test.setMock(HttpCalloutMock.class, sim);
		Test.startTest();
		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false).get(acc.Id);
		Test.stopTest();
		System.assert(r.success, String.join(r.messages, ' | ') + ' ' + sim.calls);
		Integer plain = 0;
		Integer suffixed = 0;
		for (String b : sim.bodies) {
			if (b.startsWith('POST Contact ')) {
				plain += b.contains('"LastName":"Main"') ? 1 : 0;
				suffixed += b.contains('"LastName":"Main (m)"') ? 1 : 0;
			}
		}
		System.assertEquals(1, plain, 'Invoice (= Exact main) contact unchanged: ' + sim.bodies);
		System.assertEquals(1, suffixed, 'Main-role contact gets (m): ' + sim.bodies);
	}

	@IsTest
	static void contactStep_roleContactOfMultiContactAccount_flagsAccount() {
		Contact second = syncedAccountWithSecondContact();
		AccountContactRelation acr = relation(second.Id);
		Database.update(new Account(Id = account().Id, Contact_Billing__c = second.Id), AccessLevel.SYSTEM_MODE);
		Database.update(new AccountContactRelation(Id = acr.Id, FinancialIdContact__c = 'con-guid-second', Sync_To_Financial_System__c = true), AccessLevel.SYSTEM_MODE);
		Database.update(new Account(Id = account().Id, SyncToFinancialSystem__c = false), AccessLevel.SYSTEM_MODE);

		ExactSim sim = new ExactSim();
		Test.setMock(HttpCalloutMock.class, sim);
		Test.startTest();
		Util_FinancialSystemAccount.syncFlaggedContacts(new Set<Id>{ acr.Id }, true);
		Test.stopTest();
		System.assertEquals(new List<String>(), sim.calls);
		System.assertEquals(true, account().SyncToFinancialSystem__c, 'The account sync decides the (i) / (s) suffixes');
	}

	@IsTest
	static void invoiceAddress_firstSync_takesOverExistingMainAddress() {
		// already in Exact (e.g. legacy sync) with a Main invoice address that Salesforce does not know yet
		Account acc = account();
		Database.update(new Account(Id = acc.Id, FinancialIdAccount__c = 'acc-guid-1', FinancialDebtorNumber__c = '12345', FinancialDebtorCheck__c = true,
			InvoiceAddress__Street__s = 'Postbus 226', InvoiceAddress__PostalCode__s = '7600 AE', InvoiceAddress__City__s = 'Almelo',
			InvoiceAddress__CountryCode__s = 'NL'), AccessLevel.SYSTEM_MODE);

		ExactSim sim = new ExactSim();
		sim.addressLookup = '{"d":{"results":[{"ID":"address-guid-legacy"}]}}';
		Test.setMock(HttpCalloutMock.class, sim);
		Test.startTest();
		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false).get(acc.Id);
		Test.stopTest();
		System.assert(r.success, String.join(r.messages, ' | ') + ' ' + sim.calls);
		System.assertEquals(0, sim.count('POST Address'), 'No second invoice address: ' + sim.calls);
		String body = null;
		for (String b : sim.bodies) {
			if (b.startsWith('PUT Address ') && b.contains('"Type":3')) {
				body = b;
			}
		}
		System.assertNotEquals(null, body, 'Existing Main invoice address overwritten: ' + sim.bodies);
		System.assert(body.contains('Postbus 226') && body.contains('"Main":true'), body);
		System.assertEquals('address-guid-legacy', account().FinancialIdInvoiceAddress__c);
	}

	@IsTest
	static void accountSync_retiresQueuedRemovedContacts() {
		Account acc = account();
		Database.update(new Account(Id = acc.Id, FinancialIdAccount__c = 'acc-guid-1', FinancialDebtorNumber__c = '12345', FinancialDebtorCheck__c = true,
			FinancialContactsToRetire__c = '[{"id":"con-removed","firstName":"Old","lastName":"Person"}]'), AccessLevel.SYSTEM_MODE);

		ExactSim sim = new ExactSim();
		Test.setMock(HttpCalloutMock.class, sim);
		Test.startTest();
		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false).get(acc.Id);
		Test.stopTest();

		System.assert(r.success, String.join(r.messages, ' | ') + ' ' + sim.calls);
		String body;
		for (String b : sim.bodies) {
			if (b.startsWith('PUT Contact') && b.contains('Person (DO NOT USE)')) {
				body = b;
			}
		}
		System.assertNotEquals(null, body, 'Removed contact retired: ' + sim.bodies);
		System.assert(body.contains('"Email":""') && body.contains('"IsMailingExcluded":true') && body.contains('EndDate'), body);
		System.assertEquals(null, [SELECT FinancialContactsToRetire__c FROM Account WHERE Id = :acc.Id WITH SYSTEM_MODE].FinancialContactsToRetire__c, 'Queue emptied');
	}

	@IsTest
	static void retireQueuedContact_forbiddenAndGone_isDropped() {
		Account acc = account();
		Database.update(new Account(Id = acc.Id, FinancialIdAccount__c = 'acc-guid-1', FinancialDebtorNumber__c = '12345', FinancialDebtorCheck__c = true,
			FinancialContactsToRetire__c = '[{"id":"con-gone","firstName":"Old","lastName":"Person"}]'), AccessLevel.SYSTEM_MODE);
		ExactSim sim = new ExactSim();
		sim.missingContact = 'con-gone';
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false).get(acc.Id);
		Test.stopTest();

		System.assert(r.success, String.join(r.messages, ' | ') + ' ' + sim.calls);
		System.assertEquals(null, [SELECT FinancialContactsToRetire__c FROM Account WHERE Id = :acc.Id WITH SYSTEM_MODE].FinancialContactsToRetire__c, 'Gone in Exact: entry dropped');
	}

	@IsTest
	static void retireQueuedContact_forbiddenButOnAccount_staysQueued() {
		Account acc = account();
		Database.update(new Account(Id = acc.Id, FinancialIdAccount__c = 'acc-guid-1', FinancialDebtorNumber__c = '12345', FinancialDebtorCheck__c = true,
			FinancialContactsToRetire__c = '[{"id":"con-locked","firstName":"Old","lastName":"Person"}]'), AccessLevel.SYSTEM_MODE);
		ExactSim sim = new ExactSim();
		sim.missingContact = 'con-locked';
		sim.contactLookup = '{"d":{"results":[{"ID":"con-locked","FirstName":"Old","LastName":"Person","Email":"x@sync.test"}]}}';
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false);
		Test.stopTest();

		System.assertNotEquals(null, [SELECT FinancialContactsToRetire__c FROM Account WHERE Id = :acc.Id WITH SYSTEM_MODE].FinancialContactsToRetire__c,
			'Contact exists on the Exact account: a real permission problem, the entry stays');
	}

	@IsTest
	static void draftHardwareOrder_withoutDebtorNumber_flagsAccount() {
		Account acc = account();
		Subscription25__Administration__c admin = [SELECT Id FROM Subscription25__Administration__c WITH SYSTEM_MODE LIMIT 1];
		Test_Data.createDebtorNumber(admin.Id, acc.Id, true);
		Database.update(new Account(Id = acc.Id, FinancialDebtorNumber__c = null, SyncToFinancialSystem__c = false), AccessLevel.SYSTEM_MODE);
		Order ord = Test_Data.createOrder(acc.Id, admin.Id, Date.today(), false);
		ord.Type = 'Hardware';
		ord.Status = 'Draft';
		Test.startTest();
		Database.insert(ord);
		Test.stopTest();
		System.assertEquals(true, account().SyncToFinancialSystem__c, 'Account queued for the financial system');
	}

	@IsTest
	static void save_writesOnlyTheSyncFieldsOfARelation() {
		Account acc = account();
		AccountContactRelation acr = [SELECT Id, Roles, FinancialIdContact__c, Sync_To_Financial_System__c, isMainContact__c
			FROM AccountContactRelation WHERE AccountId = :acc.Id LIMIT 1];
		acr.FinancialIdContact__c = 'con-guid';
		acr.Sync_To_Financial_System__c = false;
		Map<String, Object> saved = Util_FinancialSystemAccount.syncOwnedFields(acr).getPopulatedFieldsAsMap();
		System.assertEquals(new Set<String>{ 'Id', 'FinancialIdContact__c', 'Sync_To_Financial_System__c' }, saved.keySet(),
			'Roles (and the rest of the queried record) are never written back');
		System.assertEquals('con-guid', saved.get('FinancialIdContact__c'));
	}

	// ---------------------------------------------------------------- go-live: contact match, stale ids, force marker

	private static Account existingInExact(Boolean force) {
		Account acc = account();
		Database.update(new Account(Id = acc.Id, FinancialIdAccount__c = 'acc-guid-1', FinancialDebtorNumber__c = '12345',
			FinancialDebtorCheck__c = true, FinancialSyncForce__c = force), AccessLevel.SYSTEM_MODE);
		return account();
	}

	private static AccountContactRelation mainRelation(Account acc) {
		return [SELECT Id, FinancialIdContact__c, FinancialSystemLastSyncDate__c, Contact.FirstName, Contact.LastName FROM AccountContactRelation
			WHERE AccountId = :acc.Id AND ContactId = :acc.Contact_person__c WITH SYSTEM_MODE];
	}

	@IsTest
	static void existingAccount_contactMatchedByEmail_noDuplicate_forceCleared() {
		Account acc = existingInExact(true);
		ExactSim sim = new ExactSim();
		sim.contactLookup = '{"d":{"results":[{"ID":"exact-con-other","FirstName":"Someone","LastName":"Else","Email":"other@sync.test"},'
			+ '{"ID":"exact-con-1","FirstName":"X","LastName":"Y","Email":" MAIN@Sync.test"}]}}';
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false).get(acc.Id);
		Test.stopTest();

		System.assert(r.success, r.messages + ' ' + sim.calls);
		System.assert(!sim.body('PUT Account').contains('MainContact'), 'Account data is sent without the main contact: ' + sim.body('PUT Account'));
		System.assert(sim.bodies.contains('PUT Account {"MainContact":"exact-con-1"}'), 'Main contact set after the contact match: ' + sim.bodies);
		System.assertEquals(1, sim.count('GET Contact'), 'Exact contacts read once: ' + sim.calls);
		System.assertEquals(0, sim.count('POST Contact'), 'No duplicate contact: ' + sim.calls);
		System.assertEquals(1, sim.count('PUT Contact'), 'Matched contact updated: ' + sim.calls);
		AccountContactRelation acr = mainRelation(acc);
		System.assertEquals('exact-con-1', acr.FinancialIdContact__c, 'Matched on email (case / spaces ignored)');
		System.assertNotEquals(null, acr.FinancialSystemLastSyncDate__c);
		Account after = account();
		System.assertEquals(false, after.FinancialSyncForce__c, 'Marker cleared after a successful sync');
		System.assertNotEquals(null, after.FinancialSystemLastSyncDate__c);
	}

	@IsTest
	static void existingAccount_contactMatchedByName_whenNoEmailMatch() {
		Account acc = existingInExact(false);
		AccountContactRelation rel = mainRelation(acc);
		ExactSim sim = new ExactSim();
		sim.contactLookup = '{"d":{"results":[' + JSON.serialize(new Map<String, Object>{ 'ID' => 'exact-con-name',
			'FirstName' => rel.Contact.FirstName, 'LastName' => rel.Contact.LastName.toUpperCase(), 'Email' => 'old@address.test' }) + ']}}';
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false);
		Test.stopTest();

		System.assertEquals('exact-con-name', mainRelation(acc).FinancialIdContact__c, sim.calls + '');
		System.assertEquals(0, sim.count('POST Contact'), sim.calls);
	}

	@IsTest
	static void existingAccount_noMatchingContact_createsOne() {
		Account acc = existingInExact(false);
		ExactSim sim = new ExactSim();
		sim.contactLookup = '{"d":{"results":[{"ID":"exact-con-other","FirstName":"Someone","LastName":"Else","Email":"other@sync.test"}]}}';
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false);
		Test.stopTest();

		System.assertEquals(1, sim.count('POST Contact'), sim.calls);
		System.assert(mainRelation(acc).FinancialIdContact__c.startsWith('contact-guid-'));
	}

	@IsTest
	static void staleContactId_forbidden_isReplaced() {
		Account acc = existingInExact(false);
		AccountContactRelation rel = mainRelation(acc);
		Database.update(new AccountContactRelation(Id = rel.Id, FinancialIdContact__c = 'gone-guid'), AccessLevel.SYSTEM_MODE);
		ExactSim sim = new ExactSim();
		sim.missingContact = 'gone-guid';
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false).get(acc.Id);
		Test.stopTest();

		System.assert(r.success, r.messages + ' ' + sim.calls);
		System.assertEquals(1, sim.count('GET Contact'), 'One GET: checks the id and matches again after the 403: ' + sim.calls);
		System.assertEquals(1, sim.count('POST Contact'), sim.calls);
		String newId = mainRelation(acc).FinancialIdContact__c;
		System.assert(newId.startsWith('contact-guid-'), 'Stale id replaced');
		System.assertEquals(2, sim.count('PUT Account'), 'Account data, then the main contact (step 4): ' + sim.calls);
		System.assert(sim.bodies.contains('PUT Account {"MainContact":"' + newId + '"}'), 'Main contact set to the new contact: ' + sim.bodies);
	}

	@IsTest
	static void newExactAccount_noContactLookup() {
		Account acc = account();
		ExactSim sim = new ExactSim();
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false);
		Test.stopTest();

		System.assertEquals(0, sim.count('GET Contact'), 'A new Exact account has no contacts to match: ' + sim.calls);
	}

	@IsTest
	static void forbiddenOnContactOfTheAccount_staysAnError() {
		Account acc = existingInExact(false);
		AccountContactRelation rel = mainRelation(acc);
		Database.update(new AccountContactRelation(Id = rel.Id, FinancialIdContact__c = 'locked-guid'), AccessLevel.SYSTEM_MODE);
		ExactSim sim = new ExactSim();
		sim.missingContact = 'locked-guid';
		// the contact does exist on the Exact account: a real permission problem, never replaced by a new contact
		sim.contactLookup = '{"d":{"results":[{"ID":"locked-guid","FirstName":"X","LastName":"Y","Email":"main@sync.test"}]}}';
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false).get(acc.Id);
		Test.stopTest();

		System.assert(!r.success, sim.calls + '');
		System.assertEquals(0, sim.count('POST Contact'), sim.calls);
		System.assertEquals('locked-guid', mainRelation(acc).FinancialIdContact__c, 'Id kept');
	}

	@IsTest
	static void existingMandateInExact_isReused_noSecondMandate() {
		Account acc = existingInExact(false);
		Database.update(new Account(Id = acc.Id, Payment_Method_Contracts__c = 'I8', Bank_Account_Number__c = 'NL91ABNA0417164300',
			Bank_Account__c = 'Sync Account', FinancialIdBankAccount__c = null, FinancialIdBankMandate__c = null), AccessLevel.SYSTEM_MODE);
		ExactSim sim = new ExactSim();
		// the legacy sync created bank account + mandate in Exact, the Account has no ids yet
		sim.bankLookup = '{"d":{"results":[{"ID":"bank-legacy","BankAccount":"NL91ABNA0417164300","BankAccountHolderName":"Sync Account","Main":true}]}}';
		sim.mandateLookup = '{"d":{"results":[{"ID":"mandate-cancelled","Main":0,"CancellationDate":"/Date(1700000000000)/"},{"ID":"mandate-legacy","Main":1,"CancellationDate":null}]}}';
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false);
		Test.stopTest();

		Account after = [SELECT FinancialIdBankAccount__c, FinancialIdBankMandate__c FROM Account WHERE Id = :acc.Id WITH SYSTEM_MODE];
		System.assertEquals('bank-legacy', after.FinancialIdBankAccount__c);
		System.assertEquals('mandate-legacy', after.FinancialIdBankMandate__c, 'Existing mandate reused');
		System.assertEquals(0, sim.count('POST Mandate'), 'No second mandate: ' + sim.calls);
		System.assertEquals(0, sim.count('POST Bank'), sim.calls);
	}

	@IsTest
	static void noMandateInExact_oneIsCreated() {
		Account acc = existingInExact(false);
		Database.update(new Account(Id = acc.Id, Payment_Method_Contracts__c = 'I8', Bank_Account_Number__c = 'NL91ABNA0417164300',
			Bank_Account__c = 'Sync Account', FinancialIdBankAccount__c = null, FinancialIdBankMandate__c = null), AccessLevel.SYSTEM_MODE);
		ExactSim sim = new ExactSim();
		sim.bankLookup = '{"d":{"results":[{"ID":"bank-legacy","BankAccount":"NL91ABNA0417164300","BankAccountHolderName":"Sync Account","Main":true}]}}';
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ acc.Id }, false);
		Test.stopTest();

		System.assertEquals(1, sim.count('GET Mandate'), sim.calls);
		System.assertEquals(1, sim.count('POST Mandate'), sim.calls);
	}

	// ---------------------------------------------------------------- bank details changed after a sync

	/** An account whose bank account + mandate were sent by a previous sync (ids + bank fingerprint stored). */
	private static Account syncedWithBank() {
		Account acc = existingInExact(false);
		Account bank = new Account(Id = acc.Id, FinancialIdAccount__c = 'acc-guid-1', Payment_Method_Contracts__c = 'I8',
			Bank_Account_Number__c = 'NL91ABNA0417164300', Bank_Account__c = 'Sync Account',
			FinancialIdBankAccount__c = 'bank-old', FinancialIdBankMandate__c = 'mandate-old');
		bank.FinancialSyncState__c = JSON.serialize(new Map<String, String>{ 'bank' => Util_FinancialSystemAccount.bankFingerprint(bank) });
		Database.update(bank, AccessLevel.SYSTEM_MODE);
		return [SELECT Id, FinancialIdBankAccount__c, FinancialIdBankMandate__c FROM Account WHERE Id = :acc.Id WITH SYSTEM_MODE];
	}

	private static Boolean called(ExactSim sim, String method, String entity, String id) {
		for (String b : sim.bodies) {
			if (b.startsWith(method + ' ' + entity)) {
				return true;
			}
		}
		return false;
	}

	@IsTest
	static void ibanChanged_newBankAccount_oldMandateDeleted_newMandate() {
		Account before = syncedWithBank();
		Database.update(new Account(Id = before.Id, Bank_Account_Number__c = 'NL02RABO0123456789'), AccessLevel.SYSTEM_MODE);
		ExactSim sim = new ExactSim();
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ before.Id }, false).get(before.Id);
		Test.stopTest();

		Account after = [SELECT FinancialIdBankAccount__c, FinancialIdBankMandate__c FROM Account WHERE Id = :before.Id WITH SYSTEM_MODE];
		System.assert(r.success, r.messages + ' ' + sim.calls);
		System.assertEquals(1, sim.count('POST Bank'), 'New IBAN = new Exact bank account: ' + sim.calls);
		System.assertEquals(1, sim.count('DELETE Mandate'), 'Old mandate deleted: ' + sim.calls);
		System.assertEquals(1, sim.count('DELETE Bank'), 'Old bank account removed: ' + sim.calls);
		System.assertEquals(0, sim.count('GET Mandate'), 'No reuse after a change: ' + sim.calls);
		System.assertEquals(1, sim.count('POST Mandate'), sim.calls);
		System.assertNotEquals(before.FinancialIdBankAccount__c, after.FinancialIdBankAccount__c);
		System.assertNotEquals(before.FinancialIdBankMandate__c, after.FinancialIdBankMandate__c);
	}

	@IsTest
	static void holderNameChanged_sameBankAccount_newMandate() {
		Account before = syncedWithBank();
		Database.update(new Account(Id = before.Id, Bank_Account__c = 'Sync Account B.V.'), AccessLevel.SYSTEM_MODE);
		ExactSim sim = new ExactSim();
		sim.bankLookup = '{"d":{"results":[{"ID":"bank-old","BankAccount":"NL91ABNA0417164300","BankAccountHolderName":"Sync Account","Main":true}]}}';
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ before.Id }, false);
		Test.stopTest();

		System.assertEquals(1, sim.count('PUT Bank'), 'Holder name updated: ' + sim.calls);
		System.assertEquals(0, sim.count('DELETE Bank'), 'Same bank account stays: ' + sim.calls);
		System.assertEquals(1, sim.count('DELETE Mandate'), sim.calls);
		System.assertEquals(1, sim.count('POST Mandate'), sim.calls);
	}

	@IsTest
	static void oldMandateInUse_isCancelledInstead() {
		Account before = syncedWithBank();
		Database.update(new Account(Id = before.Id, Bank_Account_Number__c = 'NL02RABO0123456789'), AccessLevel.SYSTEM_MODE);
		ExactSim sim = new ExactSim();
		sim.mandateDeleteRefused = true;
		Test.setMock(HttpCalloutMock.class, sim);

		Test.startTest();
		Util_FinancialSystemAccount.Result r = Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ before.Id }, false).get(before.Id);
		Test.stopTest();

		System.assert(r.success, r.messages + ' ' + sim.calls);
		System.assertEquals(1, sim.count('PUT Mandate'), 'Cancelled (CancellationDate): ' + sim.calls);
		System.assert(sim.body('PUT Mandate').contains('CancellationDate'), sim.body('PUT Mandate'));
		System.assertEquals(1, sim.count('POST Mandate'), sim.calls);
	}
}
