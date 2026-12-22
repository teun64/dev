// READ ONLY: newest CommunicationNotes of DE regardless of date
Subscription25__Administration__c admin = Util_FinancialSystem.getAdministrationForReseller('5');
String body = Util_FinancialSystem.doRequest(admin, Util_FinancialSystem.CredentialPurpose.READ,
  'api/v1/' + admin.Subscription25__Twinfield_Company_Code__c + '/activities/CommunicationNotes',
  new Map<String,String>{'$select' => 'ID,Created,CreatorFullName,AccountName,Subject,Date', '$orderby' => 'Created desc', '$top' => '5'}, 'GET', null, null);
System.debug('DENOTES ' + (body == null ? 'null' : body.left(1500)));
