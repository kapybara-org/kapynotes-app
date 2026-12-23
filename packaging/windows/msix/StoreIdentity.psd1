# The Microsoft Store's identity for Kapy Notes, which build_msix.ps1 writes
# into the package. Copy each value from Partner Center, under the app's
# Product management > Product identity, exactly as shown there.
#
# PLACEHOLDERS until the name "Kapy Notes" is reserved. A package built with
# them installs for testing (tool/ci/windows_msix_check.ps1) but Partner
# Center refuses it, and the workflow labels it TEST ONLY.
@{
  # Package/Identity/Name, such as "KapybaraLLC.KapyNotes".
  IdentityName         = 'PLACEHOLDER.KapyNotes'

  # Package/Identity/Publisher, such as "CN=1A2B3C4D-…".
  Publisher            = 'CN=PLACEHOLDER-PUBLISHER'

  # Package/Properties/PublisherDisplayName: the Partner Center account's
  # publisher name, which is Kapybara Digital Private Limited's, not the App
  # Store's Kapybara LLC.
  PublisherDisplayName = 'PLACEHOLDER Kapybara Digital Private Limited'

  # The 12-character Store ID, such as "9NBLGGH4R315". Not in the package:
  # it names the listing, for ms-windows-store://pdp/?productid= links and
  # the site's Windows button.
  StoreAppId           = 'PLACEHOLDER'
}
