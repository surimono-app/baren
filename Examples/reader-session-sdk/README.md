# Reader session integration example

This standalone Swift package shows how a host application can change paper size, text scale, and margins while a document remains open. The host supplies an immutable snapshot of the manuscript and resolved layout. Baren recomposes the document; repeated equivalent requests can reuse a document-scoped cache.

The example uses the public `BarenCore` API. It has no AppKit, SwiftUI, WebKit, or external TeX runtime dependency. It is not installed in a host application by building this package.

## Worker stacks on macOS

The synchronous layout engine can exceed the stack available to a cooperative Swift task. On macOS 15 and later, each document actor drains queued jobs on a 32 MiB worker stack and releases the worker when idle. It runs the original jobs, including their cancellation state and task-local deadlines. Separate sessions can run concurrently. Linux uses the default actor executor.

Use the session from asynchronous UI code. A host that calls the synchronous core directly from a background task must also provision an adequate stack. The session executor only covers work performed by the actor.

## Pass resolved layout settings

`ResolvedReaderPage` converts a host's logical page dimensions from PDF points to millimeters and preserves fractional margins. PDF points are 1/72 inch; TeX points are 1/72.27 inch. Resolve page orientation and any booklet or N-up slot geometry in the host before creating the request. Do not subtract sheet margins a second time from an already resolved logical page.

```swift
let page = ResolvedReaderPage(
    widthPDFPoints: 297.637795,
    heightPDFPoints: 419.527559,
    marginsMM: .init(top: 15, right: 12.5, bottom: 15, left: 12.5),
    textScalePercent: 137,
    compactHandout: false
)
let request = ReaderRequest(
    entry: "main.tex", files: editorFiles, layout: page.layout,
    fontProfile: .computerModern, engineProfile: .standard
)
```

`editorFiles` is the host's manuscript dictionary. A `nil` layout preserves the manuscript's own page geometry. Text scaling also requires resolved paper dimensions and margins so that the compositor can recalculate available width and height.

## Manage preview updates

| Type | Responsibility |
| --- | --- |
| `ReaderRequest` | Own the input and settings snapshot, with a request identifier for display ordering. |
| `ReaderDocumentSession` | Serialize one document's compilation and own its cache. |
| `ReaderResultGate` | Accept only the latest requested result and reject results after the document closes. |
| `ReaderInputSnapshot` | Preserve approved dependency files as original bytes, with their origin and distribution classification. |
| `ReaderRenderCoordinator` | Manage cancellation and publication on the main actor. |
| `ReaderHTMLRequest` | Combine a compilation request with the output bitmap-origin setting. |

```swift
let session = ReaderDocumentSession()
let coordinator = ReaderRenderCoordinator<ReaderHTMLRequest, ReaderHTMLResult> {
    try await session.renderHTML($0)
}
try coordinator.submit(.init(compilation: request, bitmapOrigin: .metafont))
// When the host closes the document:
coordinator.close()
```

Cancellation and request-order checks serve different purposes: a backend can finish after cancellation, so only the latest accepted request may replace the preview. Keep the last successful preview during a later pending or failed request. `close()` rejects further results.

The cache key includes compilation inputs and layout settings, not the display request identifier. Changes to original dependency bytes, including a byte-order mark, invalidate the relevant cached input. Snapshot construction owns its bytes so later file edits do not alter a queued request. The snapshot enforces 256 files, 1 MiB per file, and 8 MiB in total, and rejects invalid logical paths before reading them.

`renderHTML` commits its candidate cache only after compilation, rendering, and the final deadline and cancellation checks succeed. A failed or cancelled render retains the previous successful cache. `resetCache()` clears the cache; it does not cancel an active job.

## Run

```sh
swift test --build-system native --package-path Examples/reader-session-sdk -j 1
swift run --build-system native --package-path Examples/reader-session-sdk -c release -j 1 ReaderSessionProof
```

The proof executable compares direct and cached compilation across paper, scale, margin, and compact-layout settings. The tests cover input snapshots, cache isolation, recovery after failure, cancellation, and stale preview results. This does not validate a particular macOS application, Apple WebKit PDF printing, post-imposition links, or physical printers. Supported reader settings and broad LaTeX compatibility remain separate requirements.
