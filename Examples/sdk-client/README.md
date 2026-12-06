# Use BarenCore from another Swift package

`ReaderCheck` compiles a supported manuscript with a reader layout and writes page JSON to standard output. It depends on the local `BarenCore` package product and exercises only its public API.

From the repository root:

```sh
swift run --build-system native --package-path Examples/sdk-client -c release ReaderCheck \
  Examples/minimal/main.tex Examples/reader-layout/a6.json
```

The example first runs a separate job with a short time limit. It then compiles the requested manuscript in the same process, checking that the earlier timeout does not corrupt subsequent compilation state. The selected paper, four margins, and text scale are passed together as a `ReaderPageLayout`.

The example is a Swift 6 package. It does not fetch any remote package dependencies. More complete preview lifecycle and cache handling are demonstrated in [reader-session-sdk](../reader-session-sdk/README.md).
