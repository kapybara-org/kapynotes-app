/// The scheme a Google iOS client answers to: its ID turned around,
/// `com.googleusercontent.apps.<id>`.
String googleIPhoneScheme(String clientId) {
  const suffix = '.apps.googleusercontent.com';
  final id = clientId.endsWith(suffix)
      ? clientId.substring(0, clientId.length - suffix.length)
      : clientId;
  return 'com.googleusercontent.apps.$id';
}

/// Where Google sends an iPhone back to, on [googleIPhoneScheme].
String googleIPhoneRedirect(String clientId) =>
    '${googleIPhoneScheme(clientId)}:/oauthredirect';
