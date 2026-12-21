# OpenScreen privacy

Draft destination: https://biermancollective.com/apps/openscreen/privacy — not published; owner must approve SDK disclosures before publication.

<!-- Release evidence: reconcile this copy against ../PRIVACY-RECONCILIATION.md#candidate-disposition-by-platform before approval. -->

OpenScreen and the OpenScreenTV companion are provided by Bierman Collective LLC. Privacy questions: privacy@biermancollective.com. Support: admin@biermancollective.com.

The apps do not require an app account and have no app-operated backend or analytics service. Regular browsing uses persistent WebKit website storage. Bookmarks and bounded browsing history are stored locally; saved addresses omit fragments and query strings, except short video and playlist IDs (`v`, `list`) on YouTube watch and playlist pages. Unlisted video and private playlist IDs kept this way are stored locally on the device. Private tabs use nonpersistent website storage and do not add history or bookmarks. Private mode does not hide activity from sites, network operators or a playback receiver.

Visited websites receive ordinary requests and may use their own cookies and tracking. Selecting native TV playback sends the selected media address/title and playback commands to that receiver, which fetches the media directly. If the page exposed external subtitle files, their addresses are sent too, and the phone or TV requests them directly from the subtitle host (no browser cookies or headers). URLs can contain access tokens. Native playback does not forward browser cookies or headers. TV playback can continue after a private phone session closes.

Native discovery advertises a service and public receiver identity on the local network. Pairing identities and remembered trust are stored in Keychain; Forget removes remembered trust. No developer-operated relay receives this traffic.

The iPhone/iPad app includes Google Cast. Private sources are excluded from that route. Its SDK declares device identifiers, product interaction and other diagnostic data for analytics and app functionality, not linked to identity or used for tracking according to the bundled manifest. The app disables Cast discovery diagnostic collection and console/file logging; that setting is not a guarantee that every SDK data flow is disabled. The native tvOS receiver has a separate dependency inventory. Its inspected unsigned archive manifests declare no collected data.

System AirPlay and third-party media sites/receivers have their own privacy practices. Visiting this website or emailing support involves separate hosting/email services. Support messages include information you choose to send; avoid credentials, private media URLs and pairing material. Contact us with privacy requests. No retention period beyond implemented app-local behavior is promised in this draft.
