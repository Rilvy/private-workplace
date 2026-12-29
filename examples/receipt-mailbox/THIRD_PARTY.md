# Sources and dependencies

Rilvy set the offline capture, transfer and receipt requirements. The original project contains Swift inbox and outbox stores and tests. AI assistance extracted them, changed the folder layout for this isolated package, added Linux compatibility and addressed storage and acknowledgement regressions. The division of historical coding work is not established.

The earlier design credits [BisonNotes-AI](https://github.com/bisonbet/BisonNotes-AI) and [utter](https://github.com/RJoshi141/utter) as architectural references for offline capture, the transfer queue and watch/phone separation. The project notes describe no copied implementation. No source, artwork or binary from those projects is included.

The Apple system frameworks Foundation and CryptoKit and the XCTest toolchain are external. The Linux target calls the installed OpenSSL 3 libcrypto EVP interface through a local system-module declaration and one header include. OpenSSL 3 uses the [Apache License 2.0](https://www.openssl.org/source/license.html). No library source, headers or object files are redistributed.
