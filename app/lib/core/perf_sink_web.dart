/// There is nowhere to put a log in a browser, and the probe is off there
/// anyway: nothing in the site build passes the define that turns it on.
library;

Future<String?> openPerfLog() async => null;

Future<void> appendPerfLog(String path, String text) async {}
