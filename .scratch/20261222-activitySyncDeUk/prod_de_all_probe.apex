// READ ONLY: current/Me through every DE connection
for (String cc : new List<String>{'NL','DE'}) for (String c : new List<String>{'GS'}) {
  try {
    HttpRequest r = new HttpRequest();
    r.setEndpoint('callout:nc_FinSys' + c + '_' + cc/api/v1/current/Me?$select=CurrentDivision,FullName');
    r.setMethod('GET'); r.setHeader('Accept','application/json'); r.setTimeout(20000);
    HttpResponse s = new Http().send(r);
    System.debug('PROBE ' + c + ' ' + s.getStatusCode() + ' ' + s.getBody().replaceAll('\\s+',' ').left(400));
  } catch (Exception e) { System.debug('PROBE ' + c + ' EX ' + e.getMessage()); }
}
