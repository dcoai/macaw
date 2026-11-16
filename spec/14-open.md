# 14 — Open and deferred questions {#open}

## By experiment, once code exists {#open-experiment}

| Question | Issue | How it's settled |
|---|---|---|
| the default state scope, and the persistence behavior's shape | macaw_compose#3 | the example-app experiment: a picker, cards and a table, and a persistent menu, with persistence switched between none, session and URL |

Grid row placement (#5) is settled by construction: placement by classes from one static stylesheet, rows included ([06 §3.3](06-pages.md#pages-grid), #154).

## Deferred until needed {#open-deferred}

| Question | Issue | Needed when |
|---|---|---|
| ids on object storage | macaw_compose#4 | an exio-backed store is built |
| `macaw_edit`'s shapes (operations, change sets, conflict display, how writes are recorded) | macaw_compose#9 | `macaw_edit` starts |
| a runtime page builder | — | after v1 ([06](06-pages.md#pages-runtime)) |

Edges of the page DAG crossing processes (persistent regions, `:shared` state's owner, cross-page pooling) are settled by `macaw_live`'s one owner and mirror protocol ([macaw_live 04](https://github.com/dcoai/macaw_live/blob/main/spec/04-cross-process.md#live-edges), #335).

## In the adopting projects {#open-adopters}

| Project | Questions | Issue |
|---|---|---|
| Collpa | live navigation when pages' observation plans differ; where token emphasis lives, and whether it narrows down share chains; the PDF résumé as a page view or an event; content in exio (spec amendment) and when its base render is taken | macaw#130 |
| metresis | placing a single panel; what a click means on a public page; a read-only alerts scope; a comparison source | metresis#556 |
| visualize | settled by #334 (owner, 2026-11-16): visualize's visuals are `macaw_frame`'s components, and its runtime is `macaw_live`'s. Open there, and not specified in Macaw: visualize's deprecation path and any migration of its stored designs and boards | visualize#940, #947 |
