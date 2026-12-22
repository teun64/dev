// READ ONLY: current/Me through the GS connections
for (String n : new List<String>{'nc_FinSysGS_NL','nc_FinSysGS_DE'}) {
  try {
    HttpRequest r = new HttpRequest();
    r.setEndpoint('callout:' + n + '/api/v1/current/Me?$select=UserName,CurrentDivision');
    r.setMethod('GET'); r.setHeader('Accept','application/json'); r.setTimeout(20000);
    HttpResponse s = new Http().send(r);
    System.debug('PROBE ' + n + ' ' + s.getStatusCode() + ' ' + s.getBody().replaceAll('\\s+',' ').substringAfter('}, ').left(250));
  } catch (Exception e) { System.debug('PROBE ' + n + ' EX ' + e.getMessage()); }
}
