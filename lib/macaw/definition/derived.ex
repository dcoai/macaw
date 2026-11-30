defmodule Macaw.Definition.Derived.Tags do
  @moduledoc false
  # The tag table of a derived source's map form: the kernel's tags and the source's own,
  # an input `$input`, a source's name `$source` and `per`'s `$identity`.
  use Macaw.Layers.Tags, live: ~w($input $source $identity)
end

defmodule Macaw.Definition.Derived do
  @moduledoc """
  A derived source's map and JSON forms (spec/15 §2): an adapter at the edge, moved from
  macaw_data (dco-tek/macaw/macaw#478 decision 2, #480). The source is the term,
  `Macaw.Data.Derived`, judged by its `new/1`.

  The form is written and read by macaw_layers' JSON adapter (`Macaw.Layers.Form`) under
  the kernel's tags and the source's own: names as strings, `per`'s `:identity` a `$atom`,
  times `$time`, an input `{name, window}` as `{"$input": [name, window]}`, a source's name
  `{"$source": name}`, `{:identity, input}` as `{"$identity": input}`, and the output
  schema in `Macaw.Definition.Schema`'s map form. **No atom is made from a document.**

  A derived source holds no URL: one the document holds (a `$url` at a window's bound) is
  `{path, {:url, reason}}` under the kernel's closed policy, never quoting it.
  """

  @behaviour Macaw.Layers.Form
  @behaviour Macaw.Base.Version

  alias Macaw.Base.{Fault, Version, Vocabulary}
  alias Macaw.Data.Derived, as: Source
  alias Macaw.Definition.Schema, as: SchemaForm
  alias Macaw.Layers.{Url, Words}
  alias Macaw.Layers.Form, as: Adapter

  @keys ~w(id from schema elixir function per input last window box region latest west south east north)a

  @doc """
  The source's map form, JSON-ready: `{:ok, map}`, or every value without a form, by path
  (a window's time not in `Etc/UTC` is `{:type, :term}`). `from_map(map) == {:ok, source}`.
  """
  @spec to_map(Source.t()) :: {:ok, map()} | {:error, [Fault.t(), ...]}
  def to_map(%Source{} = source) do
    value =
      source
      |> Map.from_struct()
      |> Map.delete(:schema)
      |> Map.reject(fn {key, value} -> value == nil or {key, value} == {:input, :rows} end)

    with {:ok, map} <- Adapter.to_map(value, __MODULE__),
         do: {:ok, Map.put(map, "schema", SchemaForm.to_map(source.schema))}
  end

  @doc "The source's JSON form: `to_map/1`, stamped `\"$version\"` and encoded."
  @spec to_json(Source.t()) :: {:ok, String.t()} | {:error, [Fault.t(), ...]}
  def to_json(%Source{} = source) do
    with {:ok, map} <- to_map(source),
         do: {:ok, JSON.encode!(Map.put(map, Version.stamp(), current()))}
  end

  @doc """
  The derived source a map form holds: through macaw_layers' gates
  (`Macaw.Layers.Form.gates/3`: the depth and item limits, the version), read by its tag
  table and keys, making no atom, its schema by `Macaw.Definition.Schema.from_map/1`, then
  judged by `Macaw.Data.Derived.new/1`. `limits:` tightens the limits. `{:ok, source}`, or
  every fault by path.
  """
  @spec from_map(map(), keyword()) :: {:ok, Source.t()} | {:error, [Fault.t(), ...]}
  def from_map(map, opts \\ []) when is_map(map), do: read(map, opts)

  @doc "As `from_map/2`, raising `ArgumentError` naming every fault."
  @spec from_map!(map(), keyword()) :: Source.t()
  def from_map!(map, opts \\ []) do
    case from_map(map, opts) do
      {:ok, source} -> source
      {:error, faults} -> raise ArgumentError, message(faults)
    end
  end

  @doc """
  The derived source a JSON document holds: as `from_map/2`, its bytes and nesting held to
  the limits before it is decoded.
  """
  @spec from_json(binary(), keyword()) :: {:ok, Source.t()} | {:error, [Fault.t(), ...]}
  def from_json(json, opts \\ []) when is_binary(json), do: read(json, opts)

  @doc "As `from_json/2`, raising `ArgumentError` naming every fault."
  @spec from_json!(binary(), keyword()) :: Source.t()
  def from_json!(json, opts \\ []) when is_binary(json) do
    case from_json(json, opts) do
      {:ok, source} -> source
      {:error, faults} -> raise ArgumentError, message(faults)
    end
  end

  @doc """
  One fault of reading a derived source as a line a person reads: a reason the kernel's
  reader gives (a limit, a URL, a tag) in macaw_layers' words (`Macaw.Layers.Words`), its
  schema's as `Macaw.Definition.Schema.format_error/1` words them, under `schema`, and every
  other as `Macaw.Data.Derived.format_error/1` words it. A URL is never quoted.

      iex> Macaw.Definition.Derived.format_error({[:from, 0, :window, :window, 0], {:url, :scheme}})
      "from.0.window.window.0: the URL's scheme is refused: this host does not allow it"
  """
  @spec format_error(Fault.t()) :: String.t()
  def format_error({[:schema | path], reason}) when path != [],
    do: "schema: " <> SchemaForm.format_error({path, reason})

  def format_error({path, reason} = fault) do
    case layers_words(reason) do
      nil -> Source.format_error(fault)
      words -> path_text(path) <> ": " <> words
    end
  end

  # The kernel's words for a reason its reader gives: `nil` for any other, and for a type,
  # which the derived source's words name first.
  defp layers_words({:type, _type}), do: nil
  defp layers_words(reason), do: Words.words(reason)

  # A path as `Macaw.Data.Derived.format_error/1` writes it.
  defp path_text([]), do: "derived source"
  defp path_text(path), do: Enum.map_join(path, ".", &to_string/1)

  defp message(faults),
    do: "not a derived source:\n" <> Enum.map_join(faults, "\n", &("  " <> format_error(&1)))

  defp read(input, opts) do
    with {:ok, value} <- value(input, opts),
         {:ok, source} <- Source.new(value),
         do: no_url(source)
  end

  # A map form or a JSON document through the gates to the value it holds, for `new/1` to
  # judge: `{:ok, value}`, or the faults of the first gate that refuses it, else every fault
  # of reading the value and the schema.
  defp value(input, opts) do
    with {:ok, map} <- Adapter.gates(input, __MODULE__, Keyword.take(opts, [:limits])) do
      {schema, map} = map |> Map.delete(Version.stamp()) |> Map.pop("schema", :absent)

      case {Adapter.from_map(map, __MODULE__), schema(schema)} do
        {{:ok, value}, {:ok, schema}} -> {:ok, put_schema(value, schema)}
        {value, schema} -> {:error, Fault.sort(faults(value) ++ faults(schema))}
      end
    end
  end

  @no_url Url.Policy.new!([])

  # A derived source holds no URL: no position of its value is one, so what is read is
  # held, once `new/1` has judged it, to the kernel's closed policy, as
  # `Macaw.Layers.Form.read/3` holds a value it has judged. A `$url` the kernel read, at a
  # window's bound, is `{path, {:url, reason}}` at the source's own path, never quoting it.
  defp no_url(source) do
    case Url.Policy.check(source, @no_url) do
      [] -> {:ok, source}
      faults -> {:error, Fault.sort(Enum.map(faults, &at_source/1))}
    end
  end

  # The check walks an input `{name, window}` by position; the source names its window.
  defp at_source({[:from, i, 1 | rest], reason}), do: {[:from, i, :window | rest], reason}
  defp at_source(fault), do: fault

  # The output schema is read by its own adapter, its faults under `[:schema]`.
  defp schema(:absent), do: {:ok, :absent}

  defp schema(form) do
    case SchemaForm.from_map(form) do
      {:ok, schema} -> {:ok, schema}
      {:error, faults} -> {:error, for({path, reason} <- faults, do: {[:schema | path], reason})}
    end
  end

  defp put_schema(value, :absent), do: value
  defp put_schema(value, schema), do: Map.put(value, :schema, schema)

  defp faults({:ok, _value}), do: []
  defp faults({:error, faults}), do: faults

  # -- the behaviors -----------------------------------------------------------------------

  # 2 (macaw_data#107): a source may read its inputs as columns, `"input"`, written only
  # when it is `:columns`. A version 1 document reads its inputs as rows, so it steps as it is.
  @doc false
  @impl Version
  def current, do: 2

  @doc false
  @impl Version
  def step(document, 1), do: {:ok, document}

  @doc false
  @impl Adapter
  def tags, do: Macaw.Definition.Derived.Tags
  @doc false
  @impl Adapter
  def keys, do: Vocabulary.table(@keys)
  @doc false
  @impl Adapter
  def atoms, do: Vocabulary.table([:identity, :rows, :columns])

  # An input `{name, window}` as `{"$input": [name, window]}`, a source's name
  # `{"$source": name}`, and `{:identity, input}` as `{"$identity": input}`, each part in
  # its own form. A part with no form leaves the term to the kernel, which refuses it at
  # its path.
  @doc false
  @impl Adapter
  def encode_value({:source, name}) when is_binary(name), do: {:ok, %{"$source" => name}}
  def encode_value({:identity, name}), do: tagged("$identity", name)

  def encode_value({name, window})
      when (is_binary(name) or is_list(name) or is_tuple(name)) and
             (is_nil(window) or is_map(window)),
      do: tagged("$input", [name, window])

  def encode_value(_term), do: :default

  defp tagged(tag, payload) do
    case Adapter.encode_term(payload, __MODULE__, [{:tag, tag}]) do
      {:ok, form} -> {:ok, %{tag => form}}
      {:error, _faults} -> :default
    end
  end

  @doc false
  @impl Adapter
  def decode_value("$input", [name, window]), do: {:ok, {name, window}}
  def decode_value("$source", name) when is_binary(name), do: {:ok, {:source, name}}
  def decode_value("$identity", name), do: {:ok, {:identity, name}}
  def decode_value(_tag, _payload), do: :default

  # A request window's region is keyed by its input's fields: names, never this type's keys.
  @doc false
  @impl Adapter
  def name_map?([{:tag, "$input"}, 1, :region]), do: true
  def name_map?(_path), do: false
end
