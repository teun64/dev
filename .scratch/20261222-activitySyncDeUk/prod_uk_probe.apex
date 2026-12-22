// READ ONLY: current/Me through every UK connection
for (String c : new List<String>{'RO','TM','FI','GS'}) {
  try {
    HttpRequest r = new HttpRequest();
    r.setEndpoint('callout:nc_FinSys' + c + '_UK/api/v1/current/Me?$select=UserName,CurrentDivision');
    r.setMethod('GET'); r.setHeader('Accept','application/json'); r.setTimeout(20000);
    HttpResponse s = new Http().send(r);
    System.debug('PROBE ' + c + ' ' + s.getStatusCode() + ' ' + s.getBody().replaceAll('\\s+',' ').substringAfter('}, ').left(250));
  } catch (Exception e) { System.debug('PROBE ' + c + ' EX ' + e.getMessage()); }
}
