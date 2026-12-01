defmodule Macaw.Definition.Schema do
  @moduledoc """
  A schema's map and JSON forms (spec/15 §1): an adapter at the edge, moved from
  macaw_data (dco-tek/macaw/macaw#478 decision 2, #480). The schema is the term,
  `Macaw.Data.Schema`, and its version never goes through this form; JSON is converted
  only here, at the edge.

  The map form is the bare list of `[name, description]` pairs, sorted by name, for a
  document that embeds a schema (a derived source's `"schema"`, a static source's
  description), whose own stamp versions it. The JSON document is an object,
  `{"$version": 1, "fields": pairs}`, on its own version line, read through the kernel's
  gates (`Macaw.Layers.Form.gates/3`) and no gate of its own.

  Every name, state and role is written by its spelling (`Macaw.Data.Schema.spell/1`),
  every word of the vocabulary (`type`, `quantity`, `polarity`, `metric_kind`) as its
  string; a reader reads each word through its closed vocabulary
  (`Macaw.Data.Schema.vocabularies/0`), so **no atom is made from a document**. What is
  read is judged by `Macaw.Data.Schema.new/1`, whose faults are the reader's: a key no
  description or entry has, a word outside its vocabulary and an entry's `"color"` each
  stay their string, for `new/1` to refuse by name.

      iex> schema = Macaw.Data.Schema.new!(%{latency: %{type: :number, unit: "ms"}})
      iex> Macaw.Definition.Schema.to_map(schema)
      [["latency", %{"type" => "number", "unit" => "ms"}]]
      iex> Macaw.Definition.Schema.from_json(Macaw.Definition.Schema.to_json(schema))
      {:ok, schema}
  """

  @behaviour Macaw.Base.Version

  alias Macaw.Base.{Fault, Version, Vocabulary}
  alias Macaw.Data.Schema
  alias Macaw.Layers.Form, as: Adapter
  alias Macaw.Layers.Words
  alias Macaw.Units.Quantity

  # A list a document gave, judged proper: an improper one fails the guard, never raises.
  defguardp is_proper_list(term) when is_list(term) and length(term) >= 0

  @stamp Version.stamp()

  # The line starts at 1: no stamped document is older. The list written before the line
  # (macaw_data#84) is lifted to version 1 by its root, not by a step.
  @doc false
  @impl Version
  def current, do: 1

  @doc false
  @impl Version
  def step(document, _from), do: {:ok, document}

  @doc """
  The schema's map form: the JSON-ready list of `[name, description]` pairs, sorted by
  name, every name, state and role written by its spelling, every word of the vocabulary
  as its string.
  """
  @spec to_map(Schema.t()) :: [[term()]]
  def to_map(%Schema{fields: fields}), do: json_form(fields)

  @doc """
  The schema's JSON document: an object stamped with the form's version,
  `{"$version": 1, "fields": pairs}`, `fields` being `to_map/1`, encoded.
  """
  @spec to_json(Schema.t()) :: String.t()
  def to_json(%Schema{} = schema),
    do: JSON.encode!(%{@stamp => current(), "fields" => to_map(schema)})

  @doc """
  The schema a map form holds: `Macaw.Data.Schema.new/1` of what it reads, `{:ok,
  schema}` or every fault by path. Anything but a list of `[string, map]` pairs is
  `{[], {:type, :schema}}`. A struct as a description or a value entry stays as given, for
  `new/1` to refuse at its path.
  """
  @spec from_map(term()) :: {:ok, Schema.t()} | {:error, [Schema.error(), ...]}
  def from_map(pairs) when is_proper_list(pairs) do
    if Enum.all?(pairs, &match?([name, d] when is_binary(name) and is_map(d), &1)),
      do: pairs |> Map.new(fn [name, d] -> {name, read_description(d)} end) |> Schema.new(),
      else: {:error, [{[], {:type, :schema}}]}
  end

  def from_map(_other), do: {:error, [{[], {:type, :schema}}]}

  @doc "As `from_map/1`, raising `ArgumentError` naming every fault."
  @spec from_map!(term()) :: Schema.t()
  def from_map!(pairs) do
    case from_map(pairs) do
      {:ok, schema} -> schema
      {:error, faults} -> raise ArgumentError, message(faults)
    end
  end

  @doc """
  The schema a JSON document holds: read through the kernel's gates
  (`Macaw.Layers.Form.gates/3`: the bytes, the scan's depth and items before any value is
  built, the decode, a newer `"$version"` refused by name, the migration, the recount),
  `limits:` tightening them, then its `"fields"` read by `from_map/1`. The document holds
  `"$version"` and `"fields"` only. A legacy document, the bare pairs written before the
  version line, has a list for its root: once its bytes and nesting pass the gates, it is
  lifted to version 1, the version whose content it is, and read from there.
  """
  @spec from_json(binary(), keyword()) :: {:ok, Schema.t()} | {:error, [Schema.error(), ...]}
  def from_json(json, opts \\ []) when is_binary(json) do
    gates = Keyword.take(opts, [:limits])

    with {:ok, document} <- json |> Adapter.gates(__MODULE__, gates) |> legacy(json, gates),
         do: fields(document)
  end

  @doc "As `from_json/2`, raising `ArgumentError` naming every fault."
  @spec from_json!(binary(), keyword()) :: Schema.t()
  def from_json!(json, opts \\ []) do
    case from_json(json, opts) do
      {:ok, schema} -> schema
      {:error, faults} -> raise ArgumentError, message(faults)
    end
  end

  @doc """
  One fault of reading a schema as a line a person reads: a reason the kernel's gates give
  (a limit, a URL, a tag) in macaw_layers' words (`Macaw.Layers.Words`), every other as
  `Macaw.Data.Schema.format_error/1` words it.

      iex> Macaw.Definition.Schema.format_error({[], {:limit, :bytes, 10, 12}})
      "schema: is 12 bytes; the limit bytes is 10"
  """
  @spec format_error(Schema.error()) :: String.t()
  def format_error({path, reason} = fault) do
    case layers_words(reason) do
      nil -> Schema.format_error(fault)
      words -> Fault.format_path(path, root: "schema") <> ": " <> words
    end
  end

  # The kernel's words for a reason its gates give: `nil` for any other, and for a type,
  # which the data model's words name first.
  defp layers_words({:type, _type}), do: nil
  defp layers_words(reason), do: Words.words(reason)

  defp message(faults),
    do: "not a schema:\n" <> Enum.map_join(faults, "\n", &("  " <> format_error(&1)))

  # The kernel's gates refuse a root that is no object by its type, once its bytes and its
  # nesting are within the limits. A list there is the legacy document, the bare pairs
  # written before the version line: lifted to version 1, the version whose content it is,
  # and held to the gates again as that document's map form.
  defp legacy({:error, [{[], {:type, :map}}]} = refused, json, gates) do
    case JSON.decode(json) do
      {:ok, pairs} when is_list(pairs) ->
        Adapter.gates(%{@stamp => 1, "fields" => pairs}, __MODULE__, gates)

      _other ->
        refused
    end
  end

  defp legacy(gated, _json, _gates), do: gated

  # The document holds the stamp and the fields, and nothing else: another key, and no
  # fields, are the kernel's faults at the key.
  defp fields(%{"fields" => pairs} = document) do
    case document |> Map.keys() |> Kernel.--([@stamp, "fields"]) |> Enum.sort() do
      [] -> from_map(pairs)
      extra -> {:error, for(key <- extra, do: {[key], :unknown_key})}
    end
  end

  defp fields(_document), do: {:error, [{["fields"], :required}]}

  # Names, states and roles are strings already (`new/1`); the adapter writes the keys
  # and the words of the vocabulary as theirs.
  defp json_form(fields) do
    fields
    |> Enum.map(fn {name, description} -> [name, write_description(description)] end)
    |> Enum.sort_by(&hd/1)
  end

  defp write_description(description) do
    Map.new(description, fn
      {:values, values} -> {"values", Enum.map(values, &write_value/1)}
      {:status, status} -> {"status", status |> Enum.map(&Tuple.to_list/1) |> Enum.sort()}
      {key, value} -> {Atom.to_string(key), Schema.spell(value)}
    end)
  end

  defp write_value(%{} = entry),
    do: Map.new(entry, fn {key, value} -> {Atom.to_string(key), value} end)

  defp write_value(value), do: value

  @attribute_table Vocabulary.table(Schema.attributes())
  @entry_table Vocabulary.table(Schema.entry_keys())
  @word_tables %{
    type: Vocabulary.table(Schema.vocabularies().type),
    polarity: Vocabulary.table(Schema.vocabularies().polarity),
    metric_kind: Vocabulary.table(Schema.vocabularies().metric_kind),
    quantity: Vocabulary.table(Quantity.all())
  }

  # A struct passes `is_map/1` and is no description, nor is it an entry: it stays as given,
  # for `new/1` to refuse at its path, and a struct that enumerates is not read by its pairs.
  defp read_description(description) when is_map(description) and not is_struct(description) do
    Map.new(description, fn {key, value} ->
      case Vocabulary.fetch(@attribute_table, key) do
        {:ok, :status} -> {:status, read_status(value)}
        {:ok, :values} when is_proper_list(value) -> {:values, Enum.map(value, &read_value/1)}
        {:ok, word} when is_map_key(@word_tables, word) -> {word, read_word(word, value)}
        {:ok, key} -> {key, value}
        :error -> {key, value}
      end
    end)
  end

  defp read_description(other), do: other

  defp read_word(word, value) when is_binary(value),
    do: Vocabulary.read(@word_tables[word], value)

  defp read_word(_word, value), do: value

  defp read_status(pairs) when is_proper_list(pairs) do
    if Enum.all?(pairs, &match?([_state, _role], &1)),
      do: Map.new(pairs, fn [state, role] -> {state, role} end),
      else: pairs
  end

  defp read_status(other), do: other

  defp read_value(entry) when is_map(entry) and not is_struct(entry) do
    Map.new(entry, fn {key, value} ->
      case Vocabulary.fetch(@entry_table, key) do
        {:ok, key} -> {key, value}
        :error -> {key, value}
      end
    end)
  end

  defp read_value(value), do: value
end
