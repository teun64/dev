// READ ONLY: which Exact user sits behind each RO connection
for (String c : new List<String>{'RO_NL','RO_DE','FI_DE','TM_DE'}) {
  try {
    HttpRequest r = new HttpRequest();
    r.setEndpoint('callout:nc_FinSys' + c + '/api/v1/current/Me?$select=UserName,Email,FullName,UserID,CurrentDivision');
    r.setMethod('GET'); r.setHeader('Accept','application/json'); r.setTimeout(20000);
    HttpResponse s = new Http().send(r);
    String b = s.getBody().replaceAll('\\s+',' ');
    System.debug('PROBE ' + c + ' ' + s.getStatusCode() + ' ' + b.substringAfter('}, ').left(300));
  } catch (Exception e) { System.debug('PROBE ' + c + ' EX ' + e.getMessage()); }
}
