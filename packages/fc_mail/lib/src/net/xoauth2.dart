import 'dart:convert';

/// The answer of the XOAUTH2 mechanism, with which [user] shows an access token
/// in place of a password.
String xoauth2(String user, String token) => base64.encode(
  utf8.encode('user=$user\u0001auth=Bearer $token\u0001\u0001'),
);
