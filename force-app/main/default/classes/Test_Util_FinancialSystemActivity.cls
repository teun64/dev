@IsTest
private class Test_Util_FinancialSystemActivity {

	private static final String ACC_GUID = '11111111-aaaa-4aaa-8aaa-000000000001';
	private static final String CONTACT_GUID = '22222222-bbbb-4bbb-8bbb-000000000001';
	private static final String USER_GUID = '33333333-cccc-4ccc-8ccc-000000000001';
	// 2026-11-01 10:00:00 UTC
	private static final Long CREATED_MS = 1793527200000L;

	/** Two pages: page 1 (note A for the account, note B for an unknown account) with __next, page 2 (note C, unknown creator). */
	private class NotesMock implements HttpCalloutMock {
		public Integer calls = 0;
		public HttpResponse respond(HttpRequest req) {
			this.calls++;
			Boolean second = req.getEndpoint().contains('skiptoken');
			List<Object> rows = new List<Object>();
			if (!second) {
				rows.add(note('aaaaaaaa-0000-4000-8000-00000000000a', 'Terugbetaald', 'Notitie A', ACC_GUID, CONTACT_GUID, USER_GUID, CREATED_MS));
				rows.add(note('bbbbbbbb-0000-4000-8000-00000000000b', 'Onbekend', 'Notitie B', 'ffffffff-0000-4000-8000-0000000000ff', null, USER_GUID, CREATED_MS + 1000));
			} else {
				rows.add(note('cccccccc-0000-4000-8000-00000000000c', 'Tweede pagina', 'Notitie C', ACC_GUID, null, 'eeeeeeee-0000-4000-8000-0000000000ee', CREATED_MS + 2000));
			}
			Map<String, Object> d = new Map<String, Object>{ 'results' => rows };
			if (!second) {
				d.put('__next', 'https://start.exactonline.nl/api/v1/1234509876/activities/CommunicationNotes?$select=ID&$skiptoken=guid\'x\'');
			}
			HttpResponse res = new HttpResponse();
			res.setStatusCode(200);
			res.setBody(JSON.serialize(new Map<String, Object>{ 'd' => d }));
			return res;
		}
	}

	private static Map<String, Object> note(String id, String subject, String notes, String account, String contact, String creator, Long created) {
		return new Map<String, Object>{
			'ID' => id, 'Subject' => subject, 'Notes' => notes, 'Account' => account, 'AccountName' => 'Acct ' + account,
			'Contact' => contact, 'ContactFullName' => contact == null ? null : 'Exact Contact', 'Creator' => creator,
			'CreatorFullName' => 'Creator Name', 'Created' => '/Date(' + created + ')/', 'Status' => 40, 'StatusDescription' => 'Gerealiseerd'
		};
	}

	@TestSetup
	static void makeData() {
		Test_Data.createAdministration(true);
		Account acc = Test_Data.createAccount('Activity BV', '9071', 'B2B', false);
		insert acc;
		acc.FinancialIdAccount__c = ACC_GUID;
		update acc;
		Contact con = new Contact(AccountId = acc.Id, LastName = 'Notitie', FirstName = 'Contact');
		insert con;
		AccountContactRelation acr = [SELECT Id FROM AccountContactRelation WHERE AccountId = :acc.Id AND ContactId = :con.Id];
		acr.FinancialIdContact__c = CONTACT_GUID;
		update acr;
		Database.insert(new Subscription25__Schedulable_Class__c(
			Name = 'Batch_FinancialSystemActivitySync',
			Subscription25__Unique_Name__c = 'Batch_FinancialSystemActivitySync'
		), AccessLevel.SYSTEM_MODE);
		System.runAs(new User(Id = UserInfo.getUserId())) {
			update new User(Id = UserInfo.getUserId(), FinancialIdUser__c = USER_GUID);
		}
	}

	private static Subscription25__Administration__c admin() {
		return [SELECT Id, Name, Reseller__c, Subscription25__Active__c, Subscription25__Synchronisation__c, Subscription25__Named_Credential__c,
			Subscription25__Twinfield_Company_Code__c, Acceptance_Environment_Available__c,
			Daily_Limit__c, FinancialRateLimitMaxPercentage__c, FinancialRateLimitRemaining__c, FinancialRateLimitResetOn__c FROM Subscription25__Administration__c LIMIT 1];
	}

	@IsTest
	static void run_postsNotes_withCreatedDateParentAndLink() {
		Test.setMock(HttpCalloutMock.class, new NotesMock());
		Test.startTest();
		Util_FinancialSystemActivity.Result res = Util_FinancialSystemActivity.run(admin(), Datetime.newInstanceGmt(2026, 10, 1), false, null, null, null);
		Test.stopTest();

		System.assertEquals(2, res.pages);
		System.assertEquals(3, res.fetched);
		System.assertEquals(2, res.posted, res.toString() + res.saveErrors);
		System.assertEquals(1, res.noAccount);
		System.assertEquals(1, res.noUser, 'note C has an unknown creator');
		System.assertEquals(1, res.withContact);
		System.assertEquals(1, res.noContact);

		List<FeedItem> items = [SELECT ParentId, Title, Body, LinkUrl, CreatedDate, CreatedById, Type, Visibility FROM FeedItem WHERE Title LIKE 'Gespreksnotitie:%' ORDER BY CreatedDate];
		System.assertEquals(2, items.size());
		FeedItem a = items[0];
		System.assertEquals('LinkPost', a.Type);
		System.assertEquals('InternalUsers', a.Visibility, 'financial notes are internal');
		System.assertEquals('Gespreksnotitie: Terugbetaald', a.Title);
		System.assertEquals(Datetime.newInstance(CREATED_MS - 3600000L), a.CreatedDate, 'created date of the note (Amsterdam wall-clock converted to UTC)');
		System.assertEquals(UserInfo.getUserId(), a.CreatedById);
		System.assert(a.LinkUrl.endsWith('/docs/MenuPortal.aspx?_Division_=1234509876&gopage=WflRequest.aspx%3FID%3D%257baaaaaaaa-0000-4000-8000-00000000000a%257d'), a.LinkUrl);
		System.assert(a.Body.contains('Notitie A'));
		System.assert(a.Body.contains('Contact: Notitie, Contact') || a.Body.contains('Contact: Contact Notitie'), a.Body);
		System.assert(a.Body.contains('Aangemaakt door: Creator Name'));
		System.assertEquals([SELECT Id FROM Account WHERE FinancialIdAccount__c = :ACC_GUID].Id, a.ParentId);
	}

	@IsTest
	static void run_secondRun_skipsDuplicates() {
		Test.setMock(HttpCalloutMock.class, new NotesMock());
		// first run in its own transaction (a callout is not allowed after DML)
		Test.startTest();
		Database.executeBatch(new Batch_FinancialSystemActivitySync(Datetime.newInstanceGmt(2026, 10, 1), false, 40, admin().Id, null), 1);
		Test.stopTest();
		System.assertEquals(2, [SELECT COUNT() FROM FeedItem WHERE Title LIKE 'Gespreksnotitie:%']);

		Util_FinancialSystemActivity.Result second = Util_FinancialSystemActivity.run(admin(), Datetime.newInstanceGmt(2026, 10, 1), false, null, null, null);

		System.assertEquals(0, second.posted);
		System.assertEquals(2, second.duplicates);
		System.assertEquals(2, [SELECT COUNT() FROM FeedItem WHERE Title LIKE 'Gespreksnotitie:%']);
	}

	@IsTest
	static void run_existingPostGetsExecutionDateOnce() {
		Test.setMock(HttpCalloutMock.class, new NotesMock());
		Test.startTest();
		Database.executeBatch(new Batch_FinancialSystemActivitySync(Datetime.newInstanceGmt(2026, 10, 1), false, 40, admin().Id, null), 1);
		Test.stopTest();
		FeedItem before = [SELECT Id, Body, CreatedDate FROM FeedItem WHERE Title = 'Gespreksnotitie: Terugbetaald'];
		System.assert(!before.Body.contains('Execution date: '));

		Map<String, Object> row = note('aaaaaaaa-0000-4000-8000-00000000000a', 'Terugbetaald', 'Notitie A', ACC_GUID, CONTACT_GUID, USER_GUID, CREATED_MS);
		row.put('Date', '/Date(1797206400000)/');
		Util_FinancialSystemActivity.Result dry = Util_FinancialSystemActivity.importRows(admin(), new List<Map<String, Object>>{ row }, true);
		System.assertEquals(1, dry.updated);
		System.assert(![SELECT Body FROM FeedItem WHERE Id = :before.Id].Body.contains('Execution date: '), 'dry run changes nothing');

		Util_FinancialSystemActivity.Result res = Util_FinancialSystemActivity.importRows(admin(), new List<Map<String, Object>>{ row }, false);
		System.assertEquals(1, res.updated);
		System.assertEquals(0, res.posted);
		FeedItem after = [SELECT Body, CreatedDate FROM FeedItem WHERE Id = :before.Id];
		System.assert(after.Body.endsWith('Execution date: 14-12-2026'), after.Body);
		System.assertEquals(before.CreatedDate, after.CreatedDate);

		Util_FinancialSystemActivity.Result again = Util_FinancialSystemActivity.importRows(admin(), new List<Map<String, Object>>{ row }, false);
		System.assertEquals(0, again.updated, 'only once');
	}

	@IsTest
	static void run_dryRun_postsNothing() {
		Test.setMock(HttpCalloutMock.class, new NotesMock());
		Test.startTest();
		Util_FinancialSystemActivity.Result res = Util_FinancialSystemActivity.run(admin(), Datetime.newInstanceGmt(2026, 10, 1), true, null, null, null);
		Test.stopTest();

		System.assertEquals(3, res.fetched);
		System.assertEquals(0, res.posted);
		System.assertEquals(1, res.noAccount);
		System.assertEquals(0, [SELECT COUNT() FROM FeedItem WHERE Title LIKE 'Gespreksnotitie:%']);
	}

	@IsTest
	static void run_pageCap_reportsHasMore() {
		Test.setMock(HttpCalloutMock.class, new NotesMock());
		Test.startTest();
		Util_FinancialSystemActivity.Result res = Util_FinancialSystemActivity.run(admin(), Datetime.newInstanceGmt(2026, 10, 1), false, 1, null, null);
		Test.stopTest();

		System.assertEquals(1, res.pages);
		System.assert(res.hasMore);
		System.assertEquals(1, res.posted);
	}

	@IsTest
	static void run_onlyAccountGuids_limitsTheRun() {
		Test.setMock(HttpCalloutMock.class, new NotesMock());
		Test.startTest();
		Util_FinancialSystemActivity.Result res = Util_FinancialSystemActivity.run(admin(), Datetime.newInstanceGmt(2026, 10, 1), false, null, new Set<String>{ ACC_GUID }, null);
		Test.stopTest();

		System.assertEquals(2, res.posted);
		System.assertEquals(0, res.noAccount, 'note B is outside the selection');
	}

	@IsTest
	static void startDate_noFeed_isBackfillWindow_withFeed_isNewestMinusOverlap() {
		Datetime d = Util_FinancialSystemActivity.startDate();
		System.assert(d < System.now().addDays(-89) && d > System.now().addDays(-91), String.valueOf(d));

		Account acc = [SELECT Id FROM Account LIMIT 1];
		Datetime postedAt = System.now().addDays(-5);
		insert new FeedItem(ParentId = acc.Id, Type = 'LinkPost', Title = Util_FinancialSystemActivity.TITLE_PREFIX + 'x', LinkUrl = 'https://x.invalid/1', Body = 'x', CreatedDate = postedAt);
		Datetime d2 = Util_FinancialSystemActivity.startDate();
		System.assert(d2 < postedAt && d2 > postedAt.addHours(-25), String.valueOf(d2));
	}

	@IsTest
	static void batch_manualDryRun_logsAndPostsNothing() {
		Test.setMock(HttpCalloutMock.class, new NotesMock());
		Test.startTest();
		Database.executeBatch(new Batch_FinancialSystemActivitySync(Datetime.newInstanceGmt(2026, 10, 1), true, 40, admin().Id, null), 1);
		Test.stopTest();

		System.assertEquals(0, [SELECT COUNT() FROM FeedItem WHERE Title LIKE 'Gespreksnotitie:%']);
		List<Event_Log__c> logs = [SELECT Message__c FROM Event_Log__c WHERE Action__c = 'importActivities'];
		System.assertEquals(1, logs.size());
		System.assert(logs[0].Message__c.contains('DRY RUN'), logs[0].Message__c);
		System.assert(logs[0].Message__c.contains('fetched=3'), logs[0].Message__c);
	}

	@IsTest
	static void batch_dailyRun_postsNotes() {
		Test.setMock(HttpCalloutMock.class, new NotesMock());
		Test.startTest();
		Database.executeBatch(new Batch_FinancialSystemActivitySync(), 1);
		Test.stopTest();
		// the default start date is 90 days back: the fixed 2026-11-01 notes only count when they fall in that window
		System.assertEquals(1, [SELECT COUNT() FROM Event_Log__c WHERE Action__c = 'importActivities']);
	}

	@IsTest
	static void parseDate_andBody() {
		// 2026-11-01 is winter time in Amsterdam: the wall-clock value is one hour ahead of real UTC
		System.assertEquals(Datetime.newInstance(CREATED_MS - 3600000L), Util_FinancialSystemActivity.parseDate('/Date(' + CREATED_MS + ')/'));
		// and back again (summer: two hours)
		Datetime summer = Datetime.newInstanceGmt(2026, 7, 1, 8, 0, 0);
		System.assertEquals(Datetime.newInstanceGmt(2026, 7, 1, 10, 0, 0), Util_FinancialSystemActivity.toExactWallClock(summer));
		System.assertEquals(summer, Util_FinancialSystemActivity.fromExactWallClock(Util_FinancialSystemActivity.toExactWallClock(summer)));
		System.assertEquals(null, Util_FinancialSystemActivity.parseDate(null));
		String body = Util_FinancialSystemActivity.buildBody(new Map<String, Object>{ 'Notes' => 'Tekst', 'CreatorFullName' => 'X', 'StatusDescription' => 'Open', 'Date' => '/Date(1797206400000)/' }, null);
		System.assert(body.startsWith('Tekst'));
		System.assert(body.contains('Status: Open'));
		System.assert(body.contains('Execution date: 14-12-2026'), body);
		System.assertEquals(Date.newInstance(2026, 12, 14), Util_FinancialSystemActivity.parseExactDate('/Date(1797206400000)/'));
		System.assertEquals(null, Util_FinancialSystemActivity.parseExactDate(null));
		System.assert(!body.contains('Contact:'));
	}

	@IsTest
	static void startDate_isPerAdministration() {
		Subscription25__Administration__c a = admin();
		Account acc = [SELECT Id FROM Account LIMIT 1];
		Datetime nlAt = System.now().addDays(-1);
		Datetime deAt = System.now().addDays(-2);
		insert new List<FeedItem>{
			new FeedItem(ParentId = acc.Id, Type = 'LinkPost', Title = Util_FinancialSystemActivity.TITLE_PREFIX + 'nl', Body = 'x', CreatedDate = nlAt,
				LinkUrl = 'https://start.exactonline.nl/docs/MenuPortal.aspx?_Division_=' + a.Subscription25__Twinfield_Company_Code__c + '&gopage=x'),
			new FeedItem(ParentId = acc.Id, Type = 'LinkPost', Title = Util_FinancialSystemActivity.TITLE_PREFIX + 'de', Body = 'x', CreatedDate = deAt,
				LinkUrl = 'https://start.exactonline.de/docs/MenuPortal.aspx?_Division_=777&gopage=x')
		};
		Datetime d1 = Util_FinancialSystemActivity.startDate(a);
		System.assert(d1 < nlAt && d1 > nlAt.addHours(-25), 'newest post of this administration: ' + d1);
		a.Subscription25__Twinfield_Company_Code__c = '777';
		Datetime d2 = Util_FinancialSystemActivity.startDate(a);
		System.assert(d2 < deAt && d2 > deAt.addHours(-25), 'other administration has its own watermark: ' + d2);
		a.Subscription25__Twinfield_Company_Code__c = '888';
		Datetime d3 = Util_FinancialSystemActivity.startDate(a);
		System.assert(d3 < System.now().addDays(-89), 'administration without posts: backfill window ' + d3);
	}

	@IsTest
	static void ukUsesLondonTimeZone_andCountryLinkDomain() {
		Subscription25__Administration__c uk = admin();
		uk.Reseller__c = '6';
		// 2026-07-01 10:00 London wall-clock (BST, UTC+1) = 09:00 UTC; Amsterdam would give 08:00 UTC
		Datetime wall = Datetime.newInstanceGmt(2026, 7, 1, 10, 0, 0);
		Datetime real = Util_FinancialSystemActivity.parseDate('/Date(' + wall.getTime() + ')/', Util_FinancialSystemActivity.zone(uk));
		System.assertEquals(Datetime.newInstanceGmt(2026, 7, 1, 9, 0, 0), real);
		System.assertEquals(wall, Util_FinancialSystemActivity.toExactWallClock(real, Util_FinancialSystemActivity.zone(uk)));
		Subscription25__Administration__c de = admin();
		de.Reseller__c = '5';
		System.assertEquals(Datetime.newInstanceGmt(2026, 7, 1, 8, 0, 0), Util_FinancialSystemActivity.parseDate('/Date(' + wall.getTime() + ')/', Util_FinancialSystemActivity.zone(de)));
	}

	@IsTest
	static void creatorWithoutFinancialId_isMatchedByName() {
		User u = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
		String name = [SELECT Name FROM User WHERE Id = :UserInfo.getUserId()].Name;
		Map<String, Object> row = note('dddddddd-0000-4000-8000-00000000000d', 'Op naam', 'Notitie D', ACC_GUID, null, 'abababab-0000-4000-8000-0000000000ab', CREATED_MS);
		row.put('CreatorFullName', name);
		Util_FinancialSystemActivity.Result res = Util_FinancialSystemActivity.importRows(admin(), new List<Map<String, Object>>{ row }, false);
		System.assertEquals(1, res.posted, res.toString() + res.saveErrors);
		System.assertEquals(0, res.noUser, 'matched by name');
		System.assertEquals(u.Id, [SELECT CreatedById FROM FeedItem WHERE Title = 'Gespreksnotitie: Op naam'].CreatedById);
	}
}
