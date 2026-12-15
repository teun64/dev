// ACC: removes the synthetic test notes
List<FeedItem> f = [SELECT Id FROM FeedItem WHERE Title LIKE 'Gespreksnotitie: TEST%'];
System.debug('R deleting ' + f.size());
delete f;
