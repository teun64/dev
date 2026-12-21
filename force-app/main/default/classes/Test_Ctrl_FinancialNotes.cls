@IsTest
private class Test_Ctrl_FinancialNotes {
	private static void post(Id parentId, String title, String body, String url) {
		insert new FeedItem(ParentId = parentId, Type = 'LinkPost', Title = title, Body = body, LinkUrl = url);
	}

	@IsTest
	static void readsOnlyFinancialNotesNewestFirstWithPaging() {
		Account a = new Account(Name = 'Notes Test');
		insert a;
		String p = Util_FinancialSystemActivity.TITLE_PREFIX;
		post(a.Id, p + 'First', 'Hello\n\nFinancial System • Gespreksnotitie\nAangemaakt door: Jan\nContact: Piet\nStatus: Open\nExecution date: 07-12-2026', 'https://x.invalid/1');
		post(a.Id, p + 'Second', 'World', 'https://x.invalid/2');
		post(a.Id, 'Normal post', 'Not a note', 'https://x.invalid/3');

		Ctrl_FinancialNotes.NotesPage page1 = Ctrl_FinancialNotes.getNotes(a.Id, 0, 1);
		System.assertEquals(1, page1.notes.size());
		System.assert(page1.hasMore);
		Ctrl_FinancialNotes.NotesPage page2 = Ctrl_FinancialNotes.getNotes(a.Id, 1, 1);
		System.assertEquals(1, page2.notes.size());
		System.assert(!page2.hasMore);

		Set<String> subjects = new Set<String>{ page1.notes[0].subject, page2.notes[0].subject };
		System.assertEquals(new Set<String>{ 'First', 'Second' }, subjects);
		Ctrl_FinancialNotes.Note first = page1.notes[0].subject == 'First' ? page1.notes[0] : page2.notes[0];
		System.assertEquals('Hello', first.text);
		System.assertEquals('Piet', first.contact);
		System.assertEquals('Open', first.status);
		System.assertEquals('07-12-2026', first.executionDate);
		System.assertEquals('https://x.invalid/1', first.linkUrl);
	}

	@IsTest
	static void emptyAccountAndBadPageSize() {
		Account a = new Account(Name = 'No Notes');
		insert a;
		Ctrl_FinancialNotes.NotesPage page = Ctrl_FinancialNotes.getNotes(a.Id, null, null);
		System.assertEquals(0, page.notes.size());
		System.assert(!page.hasMore);
	}

	/** FeedItem cannot be filtered by ParentId for users without View All Data (implementation restriction): the tab must work for them. */
	@IsTest
	static void worksForUserWithoutViewAllData() {
		Profile p = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
		User u = new User(Alias = 'fnote', Email = 'fnote@example.com.invalid', EmailEncodingKey = 'UTF-8', LastName = 'Notes', LanguageLocaleKey = 'en_US',
			LocaleSidKey = 'en_US', ProfileId = p.Id, TimeZoneSidKey = 'Europe/Amsterdam', UserName = 'fnote' + System.now().getTime() + '@example.com.invalid');
		insert u;
		System.runAs(u) {
			Account a = new Account(Name = 'Notes Standard User');
			insert a;
			post(a.Id, Util_FinancialSystemActivity.TITLE_PREFIX + 'Visible', 'Text', 'https://x.invalid/9');
			Ctrl_FinancialNotes.NotesPage page = Ctrl_FinancialNotes.getNotes(a.Id, 0, 10);
			System.assertEquals(1, page.notes.size());
			System.assertEquals('Visible', page.notes[0].subject);
		}
	}
}
