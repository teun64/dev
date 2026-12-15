Savepoint sp = Database.setSavepoint();
Account a = [SELECT Id FROM Account LIMIT 1];
FeedItem f = new FeedItem(ParentId = a.Id, Type = 'LinkPost', Title = 'ZZPROBE subject', LinkUrl = 'https://example.invalid/fs/ZZPROBE-1', Body = 'ZZPROBE body\nFinancial System ID: zzprobe-1', CreatedDate = Datetime.now().addDays(-30), CreatedById = UserInfo.getUserId());
try { insert f; System.debug('R insert OK ' + f.Id); } catch (Exception e) { System.debug('R insert ERR ' + e.getMessage()); }
for (String q : new List<String>{
  'SELECT Id, CreatedDate FROM FeedItem WHERE Title LIKE \'ZZPROBE%\'',
  'SELECT Id FROM FeedItem WHERE LinkUrl LIKE \'%ZZPROBE%\'',
  'SELECT Id FROM FeedItem WHERE Body LIKE \'%zzprobe-1%\'',
  'SELECT MAX(CreatedDate) m FROM FeedItem WHERE Title LIKE \'ZZPROBE%\''}) {
  try { System.debug('R ' + q + ' => ' + Database.query(q)); } catch (Exception e) { System.debug('R ' + q + ' ERR ' + e.getMessage().left(120)); }
}
Database.rollback(sp);
