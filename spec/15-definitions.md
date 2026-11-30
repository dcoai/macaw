# 15 — Definition documents {#definitions}

**macaw reads and writes definition documents:** a schema, a derived source and a static source, as JSON and as maps. They are adapters at the edge, where macaw is: JSON is converted only there, and nothing inside macaw_data is JSON-shaped. They were macaw_data's (`to_map`, `to_json`, `from_map` and `from_json` on `Macaw.Data.Schema`, `Macaw.Data.Derived` and `Macaw.Data.Source.Static`), and moved here with the package map (dco-tek/macaw/macaw#478 decision 2, #480, #484), so macaw_data takes and gives plain values only.

- **The term is the definition.** `Macaw.Data.Schema`, `Macaw.Data.Derived` and `Macaw.Data.Source.Static` are the values; the forms are representations of them. What a reader reads is judged by macaw_data's own constructors (`Schema.new/1`, `Derived.new/1`, `Static.assemble/3`), whose faults are the reader's.
- **The readers use macaw_data's public API only** ([macaw_data 01 §1.11](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-schema-json), macaw_data#453): its vocabularies (`Schema.vocabularies/0`, `Schema.attributes/0`, `Schema.entry_keys/0`, `Parameter.keys/0`, `Description.capabilities/0`), `Schema.spell/1`, and the static source's parts (`Static.assemble/3`, `Static.judge/2`).
- **Each form keeps its version line and stamp,** so a document written before the move reads back the same (§5).
- Every reader answers `{:ok, value}` or `{:error, faults}`, and its `!` twin raises `ArgumentError` naming exactly those faults ([00 §5](00-overview.md)).

## 1. The schema {#definitions-schema}

`Macaw.Definition.Schema` is a schema's map and JSON forms. **It is an adapter at the edge:** the schema's identity, equality and validity are its term's, and the schema's version never goes through it ([macaw_data 01 §1.10](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-schema-version)).

**The map form,** `to_map/1`, is a list of `[name, description]` pairs sorted by name: every description key by its string, every name, state and role as the string the schema holds (`Schema.spell/1`), every word of the vocabulary (`type`, `quantity`, `polarity`, `metric_kind`) as its string, `status` as sorted `[state, role]` pairs, `bounds`, `values` and booleans as they are, a value entry a map of its keys' strings.

**The JSON document is versioned; the map form is not** (macaw_data#84). `to_json/1` writes an object, `{"$version": 1, "fields": [[name, description], …]}`: the stamp is the schema form's own version line (`Macaw.Base.Version`, [macaw_base 01 §4](https://github.com/dcoai/macaw_base/blob/main/spec/01-base.md#base-versions)), current 1, and `fields` is `to_map/1`. `to_map/1` stays the bare list, for a document that embeds a schema (a derived source's `"schema"`, §2; a static source's description, §3): the kernel's stamp sits only at a document's root, so what embeds it versions it.

```test:definition-schema-form
to_map/1 is the sorted pairs with every name, state, role and word by its spelling, status as sorted pairs, bounds and values as they are, and to_json/1 is them stamped under fields
```

**Reading** (`from_map/1`, `from_json/2`):
- `from_json/2` reads through the kernel's gates, `Macaw.Layers.Form.gates/3` ([macaw_layers 01 §5](https://github.com/dcoai/macaw_layers/blob/main/spec/01-kernel.md#kernel-gates)), and has no gate of its own: the byte limit; the scan that stops at a depth or items limit before any value is built; the decode, where malformed JSON is the kernel's `{[], {:json, words}}`; the version, where a newer stamp is refused by name, `{[], {:newer_schema, needs, 1}}`, before anything else is read, and a stamp that is no positive integer is `{["$version"], {:type, :pos_integer}}`; the migration; and the recount. `limits:` tightens them; limits that are none are faults under `[:limits]`, nothing read. The object holds `"$version"` and `"fields"` only: another key is `{[key], :unknown_key}`, and no `"fields"` is `{["fields"], :required}`. `format_error/1` words a reason of the kernel's gates (a limit, a URL, a tag) in the kernel's words (`Macaw.Layers.Words`), and every other as `Macaw.Data.Schema.format_error/1` does, the general reasons (malformed JSON, a newer stamp) in macaw_base's (`Macaw.Base.Fault`);
- **a legacy document,** the bare list written before macaw_data#84, has no stamp and no object root. **It is told by its root**, a list, which no version of the object has. Once the gates have held its bytes and nesting to the limits, it is lifted to version 1, `{"$version": 1, "fields": list}`, the version whose content it is, and held to the gates again as that document's map form, so every later migration step applies to it. A root that is neither an object nor a list is the kernel's `{[], {:type, :map}}`;
- each word is read through its own closed vocabulary, and every name, state and role is a string: **no atom is made from a document**;
- an entry's `"color"`, in any form, stays its string key, for `new/1` to refuse by name (`:unknown_entry_key`): a schema holds no color ([macaw_data 01 §1.7](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-schema-colors));
- a key no description or entry has stays its string, and a word outside its vocabulary stays its string, for `new/1` to refuse by name;
- anything but a list of `[string, map]` pairs is `{[], {:type, :schema}}`;
- a struct is a map and no description, nor a value entry, so it stays as given, for `new/1` to refuse at its path: `{[name], {:type, :description}}`, `{[name, :values], {:type, :values}}`. A struct that enumerates, a `MapSet` of pairs, is not read by them;
- **a schema holds no URL:** the reader reads no `$url` (no position of a schema is a URL), so one stays its object, refused by `new/1` by type at its position.

```test:definition-schema-read
from_json/2 reads words through their vocabularies, names and states as strings, refuses an entry's color in any form by name, refuses an unknown word or key by new/1, refuses a $url by type, refuses a non-schema and malformed JSON, and applies the byte and depth limits; from_map/1 reads to_map/1's form and answers a struct at its path
```

```test:definition-schema-document
to_json/1 is the object stamped $version 1 with the pairs under fields, to_map/1 the bare pairs; from_json/2 reads it back; a newer stamp is refused by name before the fields are read, a stamp of 0 by type; a key beside the two and no fields are the kernel's faults; the kernel's reasons are worded in its words
```

```test:definition-schema-legacy
a legacy list document reads to the same schema, lifted to version 1, its bytes and depth held to the limits first; a root that is neither an object nor a list is refused by type
```

A schema read back from its JSON form has the same version and the same JSON form, its entries' names and `:term` fields included; one spelled with strings, as JSON spells it, reads back exactly.

```test:definition-schema-round-trip
for generated schemas, value entries with names and :term fields among them, the schema read back from its JSON has its version and its JSON, a string-spelled one reads back exactly, and a schema spelled with atoms is the one spelled with strings
```

```test:definition-schema-twins
from_map!/1 and from_json!/2 answer the schema, or raise ArgumentError naming every fault in the schema's words
```

## 2. The derived source {#definitions-derived}

`Macaw.Definition.Derived` is a derived source's map and JSON forms ([macaw_data 02 §1](https://github.com/dcoai/macaw_data/blob/main/spec/02-derived.md)), written and read by macaw_layers' JSON adapter, `Macaw.Layers.Form` ([macaw_layers 01 §6](https://github.com/dcoai/macaw_layers/blob/main/spec/01-kernel.md#kernel-forms)), with the derived source as a document type of it. The tags are the kernel's (`$atom`, `$time`, `$url`, `$version`) and the source's own, in one tag table (`Macaw.Layers.Tags`); there is no other tag scheme.

`to_map/1` writes the source's **map form**, JSON-ready: `{:ok, map}`, or every value without a form at its path, such as a window's time that is not in `Etc/UTC` (`{:type, :term}`). The kernel writes every term it knows (a name its string, a map's atom key its spelling, `:identity` the `$atom` `{"$atom": "identity"}`, a time `{"$time": "ISO 8601"}`), and the source writes its tuples under its own tags, each part in its own form:

| Value | Map form |
|---|---|
| `id`, `elixir`, `function` | the string; a `nil` key is absent |
| an input `{name, window}` | `{"$input": [name, window]}` |
| a short id, a path | the string, the list of strings |
| `{:source, name}` | `{"$source": name}` |
| a window | `null`, `{"last": n}`, or a request object of the keys it has: `"window"` `[from, to]`, `"box"` `{"west", "south", "east", "north"}`, `"region"` an object keyed by its fields' names, `"latest"` a boolean, each time `{"$time": …}` |
| `per` | `{"$atom": "identity"}`, or `{"$identity": input}` |
| `input` | `{"$atom": "columns"}` for `:columns`; absent for `:rows`, which a reader also takes as `{"$atom": "rows"}` |
| `schema` | `Macaw.Definition.Schema.to_map/1` of it (§1) |

A region is a **name map**: its keys are field names, never the form's keys, written as the names they are and escaped when they start with `$` (`Macaw.Layers.Tags.escape/1`). `to_json/1` is the map form encoded, stamped `"$version"` with the form's version, 2. **Version 2** (macaw_data#107) added `"input"`. A version 1 document has none, so its source reads rows, and it steps to version 2 as it is.

**Reading** is the adapter's, and judging is `Macaw.Data.Derived.new/1`'s. `from_map(map, opts)` and `from_json(json, opts)` take a map form or a JSON document through the gates (`Macaw.Layers.Form.gates/3`: a JSON document's bytes, then its nesting and counts within `Macaw.Layers.Limits`, `limits:` tightening them, and limits that are none faults under `[:limits]` before anything is read; the version, a newer stamp refused by name; the migration), read the value from the map form by the tag table and the form's keys (an unknown tag is `{:unknown_tag, tag}` at its path, a key the form does not have stays its string, which `new/1` refuses as `:unknown_key`, a `$atom` other than `identity` is `{:unknown_atom, spelling}`, naming the spelling), read the schema by `Macaw.Definition.Schema.from_map/1`, its faults at `[:schema | path]`, and then judge the value by `new/1`. Reading makes no atom: every atom it gives is one of the form's closed tables.

**A derived source holds no URL.** No position of its value is a URL, so no host has one to allow, and its reads take no `urls:` policy. The one place a read value can hold any term is a window's bound (a `window` or `region` range end), so once `new/1` has judged the value, the reader holds it to the kernel's closed policy, a `Macaw.Layers.Url.Policy` that allows no host, as `Macaw.Layers.Form.read/3` holds a value it has judged ([macaw_layers 01 §8.3](https://github.com/dcoai/macaw_layers/blob/main/spec/01-kernel.md#kernel-url-policy)). A URL, whatever its scheme, `https` included, is `{path, {:url, reason}}` at the source's own path (`[:from, i, :window, :window, 0]`). One the kernel's reader refuses as no URL (`:userinfo`, `:relative`, `:malformed`, …) is refused there, at the document's path. `format_error/1` words both in the kernel's words (`Macaw.Layers.Words`), **never quoting the URL**; every other fault as `Macaw.Data.Derived.format_error/1` does, its schema's as `Macaw.Definition.Schema.format_error/1` does under `schema`. A document with no URL reads as it did.

`from_map(to_map(derived)) == {:ok, derived}`, and likewise through JSON, for every valid source with a form. A document that holds derived sources (a page) writes each in this form.

```test:definition-derived-inverse
from_map(to_map) and from_json(to_json) give back an equal source, its schema the same version, for every input form, window form and per form, an elixir and a function source, times and a region among them; the tags are the kernel's and the source's own; input: :columns is written, :rows is not, and a version 1 document reads as rows
```

```test:definition-derived-no-url
a $url at a window's bound or a region's range end is refused as {:url, reason} at the source's path, under every scheme, https included, through the map and the JSON form; one that is no URL is refused by the kernel's reader; no fault's words quote the URL; a source with no URL reads as before
```

```test:definition-derived-gates
from_json refuses input over the byte or depth limit before reading it, a newer version by name, an unknown tag and an unknown key by name, a $atom outside the form's atoms, and makes no atom of a document's names; Derived.new/1 refuses a map form key by key
```

```test:definition-derived-twins
from_map!/2 and from_json!/2 answer the source, or raise ArgumentError naming every fault in the derived source's words
```

## 3. The static source {#definitions-static}

`Macaw.Definition.Static` is a static source's map and JSON forms ([macaw_data 01 §10.4](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-static)), so a captured static source travels in a bundle:
- **The form** holds `"delivery"`, the stored answer: the rows as the columns they pack into under the schema's types (`[name, type, values]` each, in the table's order, `Static.judge/2`), the served facts, the origin and the schema's version; `"description"`, the schema in `Macaw.Definition.Schema`'s map form (§1) beside its other facts; and `"captured"`.
- **Values are written type-free,** as JSON holds them, and what it can't by a tag: a `DateTime` in `Etc/UTC` `{"$time": iso}`, a `NaiveDateTime` `{"$naive": iso}`, a `Date` `{"$date": iso}`, a `Duration` `{"$duration": iso}`, a point `{"$point": [x, y]}`. An atom is written as its string, so a name or a category reads back as its string, as a packed table reads it; a key that starts with `$` is written with a second. A value with none of these forms (a time in another zone, a tuple, a function, a string that is not UTF-8) is `to_map/1`'s `{path, {:type, :term}}`, and nothing is encoded. A parameter of a document type or with `legal_for` names atoms of an open set, so it has no form either.
- **Reading** (`from_map/2`, `from_json/2`) goes through the kernel's gates on the form's own version line (current 1), `limits:` tightening or raising them, then reads making no atom (each word through its closed vocabulary) and judges as `Static.capture/2` judges an answer: the rows packed as a `Macaw.Data.Table` of the written types, the delivery by `Delivery.new/2`, the description by `Description.new/1`, its schema by `Macaw.Definition.Schema.from_map/1`, held together by `Static.assemble/3`. Every fault at once: a key the form does not have is `{[key], :unknown_key}`, a missing one `{[key], :required}`, a tag it does not read `{path, {:unknown_tag, tag}}`, a word outside its table `{path, {:enum, words}}`, a value of the wrong shape `{path, {:type, type}}`, and a description supporting anything `{[:description, :supports], :static}`. `format_error/1` words a tag it does not read, another reason of the kernel's gates (a limit, a URL) in the kernel's words (`Macaw.Layers.Words`), and every other fault in the static source's words.

`from_map(to_map(source))` is a source whose `to_map/1` is the same map, which fetched answers the same rows, packed, and the same served facts in the form's terms.

```test:definition-static-forms
for generated deliveries, the map and JSON forms round-trip, served facts, origin and description equal, rows packed equal, drawn alike; times of each kind, points, durations, a $ key and parameters have forms, a table read back equal; a value with no form and a parameter of a document type or with legal_for are to_map's faults by path; a missing, an unknown and a mistyped key, an unknown tag, a word outside its vocabulary, a supporting description, rows that do not pack, a newer version and limits each answer their fault, and the twins raise ArgumentError
```

## 4. Untrusted documents {#definitions-untrusted}

**A definition document comes from elsewhere,** so no reader raises on it ([00 §5](00-overview.md)): over generated malformed documents, each of `Macaw.Definition.Schema.from_map/1` and `from_json/2`, `Macaw.Definition.Derived.from_map/2` and `from_json/2`, and `Macaw.Definition.Static.from_map/2` and `from_json/2` answers `{:ok, value}` or `{:error, faults}`, and its `!` twin raises `ArgumentError` exactly where it answers faults. A list in a valid document made improper, at every position, is answered too: `is_list/1` passes an improper list and `Enum` raises on it, so each reader judges a list it is given before walking it. And reading a document **makes no atom** of its names, states, roles, words or tags.

```test:definition-untrusted
for generated malformed schema, derived and static documents, map and JSON, each reader answers a value or faults and its twin raises ArgumentError there; a struct in a schema is answered at its path on every run; every list of a valid schema and static form made improper is answered; reading a schema's JSON makes no atom of a name, a state, a role, an unknown word or a color's tag
```

## 5. Documents written before the move {#definitions-compatibility}

**A document macaw_data's reader wrote reads back the same here,** and is written the same: each form kept its keys, its tags and its version line when it moved. The test holds a schema, a derived source and a static source document as macaw_data wrote them (before macaw_data#454 removed its readers), byte for byte.

```test:definition-compatibility
a schema, a derived source and a static source document written by macaw_data's reader read back through macaw's to the value they were written from, and macaw writes each back byte for byte
```
