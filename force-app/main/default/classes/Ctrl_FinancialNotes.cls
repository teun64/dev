/**
 * Entry point of the Financial Notes tab (LWC financialNotes) on the Account page. Shows the conversation notes
 * (Gespreksnotities) that Batch_FinancialSystemActivitySync imported from the financial system as feed posts
 * (FeedItem Title starts with Util_FinancialSystemActivity.TITLE_PREFIX). Reads with sharing, so a user only sees
 * the notes of accounts (and posts) they may see. No callout: the notes are already in Salesforce.
 */
public with sharing class Ctrl_FinancialNotes {
	public static final Integer MAX_PAGE_SIZE = 50;
	private static final Integer MAX_SCAN = 2000;
	private static final String FOOTER_MARKER = 'Financial System • ';

	public class Note {
		@AuraEnabled public Id id;
		@AuraEnabled public String subject;
		@AuraEnabled public String text;
		@AuraEnabled public Datetime createdDate;
		@AuraEnabled public String createdBy;
		@AuraEnabled public String contact;
		@AuraEnabled public String status;
		@AuraEnabled public String executionDate;
		@AuraEnabled public String linkUrl;
	}

	public class NotesPage {
		@AuraEnabled public List<Note> notes = new List<Note>();
		@AuraEnabled public Boolean hasMore = false;
	}

	@AuraEnabled
	public static NotesPage getNotes(Id accountId, Integer offset, Integer pageSize) {
		Integer size = Math.min(Math.max(pageSize == null ? 20 : pageSize, 1), MAX_PAGE_SIZE);
		Integer skip = Math.max(offset == null ? 0 : offset, 0);
		NotesPage result = new NotesPage();
		try {
			// AccountFeed, not FeedItem: users without View All Data cannot filter FeedItem by ParentId (implementation
			// restriction). Title cannot be filtered on AccountFeed, so the prefix and the paging are applied here.
			Integer seen = 0;
			for (AccountFeed f : [
				SELECT Id, Title, Body, LinkUrl, CreatedDate, CreatedBy.Name
				FROM AccountFeed
				WHERE ParentId = :accountId AND Type = 'LinkPost'
				ORDER BY CreatedDate DESC
				LIMIT :MAX_SCAN
			]) {
				if (f.Title == null || !f.Title.startsWith(Util_FinancialSystemActivity.TITLE_PREFIX)) continue;
				if (seen++ < skip) continue;
				if (result.notes.size() == size) {
					result.hasMore = true;
					break;
				}
				result.notes.add(toNote(f));
			}
		} catch (Exception e) {
			throw new AuraHandledException('Could not read the financial notes: ' + e.getMessage());
		}
		return result;
	}

	/** Body layout is written by Util_FinancialSystemActivity.buildBody: note text, blank line, footer lines. */
	@TestVisible
	private static Note toNote(AccountFeed f) {
		Note n = new Note();
		n.id = f.Id;
		n.subject = f.Title == null ? '' : f.Title.removeStart(Util_FinancialSystemActivity.TITLE_PREFIX);
		n.createdDate = f.CreatedDate;
		n.createdBy = f.CreatedBy.Name;
		n.linkUrl = f.LinkUrl;
		String body = f.Body == null ? '' : f.Body;
		Integer cut = body.lastIndexOf(FOOTER_MARKER);
		String footer = '';
		if (cut >= 0) {
			footer = body.substring(cut);
			body = body.substring(0, cut);
		}
		n.text = body.trim();
		for (String line : footer.split('\n')) {
			if (line.startsWith('Contact: ')) n.contact = line.removeStart('Contact: ');
			else if (line.startsWith('Status: ')) n.status = line.removeStart('Status: ');
			else if (line.startsWith('Execution date: ')) n.executionDate = line.removeStart('Execution date: ');
		}
		return n;
	}
}
