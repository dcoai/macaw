defmodule Macaw.State.Source do
  @moduledoc """
  A state source a surface declares (spec/03 §1.1): `%Macaw.State.Source{type, values,
  initial, scope, persist, snapshot}`.

    * `type`, a data-model type, as a parameter's: `:time`, `:number`, `:category`,
      `:text`, `:color` or `:point`; required;
    * `values`, the closed list of legal values, each of the type, or `nil` for any
      value of the type;
    * `values_from`, legal values from data (spec/03 §1.7, spec/07 §2.2): `"source.field"`,
      the current values of a field of one of the host's sources, checked at each change,
      or `nil`; never beside `values`;
    * `multi`, whether it holds several values, a list of distinct values of the type,
      `false` by default, and `max`, the most it holds, a positive integer, or `nil` for no
      bound;
    * `initial`, the value before any event: a literal of the type and among `values`,
      `nil` for none, `{:host, key}`, a value the host gives under `key`, a name, or
      `{:param, name}`, the value of the page param `name` (spec/06 §5);
    * `scope`, where it lives (spec/03 §2, §2.1): `:surface`, one surface instance's, the
      default; `:page`, the page's; `:region`, a persistent region's content's;
      `:session`, the visit's; `:viewer`, the viewer's, across visits; `:shared`, one value
      for every viewer of the surface, held by its owner; or `:local`, the browser's only,
      declared but never held on the server;
    * `persist`, whether a host's persistence keeps it (spec/03 §3): `true` by default,
      `false` to keep it out (a typed search, anything personal);
    * `snapshot`, whether a state snapshot holds it (spec/03 §4): `true` by default,
      `false` to keep it out of snapshots even when it persists;
    * `from`, `nil`, or `{:export, surface, name}` for a **mirror** of another surface's
      export (spec/03 §5.2): its value the export's, put by the page, never set by an
      action, never persisted or snapshotted, at `:surface` scope and with no `initial`.

  A literal given as an atom, for a `:category` or `:text` source, is read as its
  spelling, and no atom is made.
  """

  alias Macaw.Data.Parameter
  alias Macaw.Layers.Names

  @enforce_keys [:type]
  defstruct type: nil,
            values: nil,
            values_from: nil,
            multi: false,
            max: nil,
            initial: nil,
            scope: :surface,
            persist: true,
            snapshot: true,
            from: nil

  @type t :: %__MODULE__{
          type: :time | :number | :category | :text | :color | :point,
          values: [term(), ...] | nil,
          values_from: String.t() | nil,
          multi: boolean(),
          max: pos_integer() | nil,
          initial: term() | {:host, String.t()} | {:param, String.t()} | nil,
          scope: :local | :surface | :page | :region | :session | :viewer | :shared,
          persist: boolean(),
          snapshot: boolean(),
          from: {:export, String.t(), String.t()} | nil
        }

  @types [:time, :number, :category, :text, :color, :point]
  @scopes [:local, :surface, :page, :region, :session, :viewer, :shared]
  @keys [:type, :values, :values_from, :multi, :max, :initial, :scope, :persist, :snapshot, :from]
  @values_from ~r/\A[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*\z/

  @doc """
  The scopes a state source may live in (spec/03 §2.1), the seven: `:local`, `:surface`,
  `:page`, `:region`, `:session`, `:viewer` and `:shared`.
  """
  @spec scopes() :: [atom(), ...]
  def scopes, do: @scopes

  @doc "The types a state source may have."
  @spec types() :: [atom(), ...]
  def types, do: @types

  @doc """
  A state source from a map or keyword list with atom keys: `{:ok, source}` or every
  fault at once, by path from the entry.

      iex> Macaw.State.Source.new(%{type: :category, values: ["asc", "desc"], initial: :asc})
      {:ok, %Macaw.State.Source{type: :category, values: ["asc", "desc"], values_from: nil, multi: false, max: nil, initial: "asc", scope: :surface, persist: true, snapshot: true, from: nil}}
      iex> Macaw.State.Source.new(%{type: :number, initial: "high", scope: :global})
      {:error, [{[:initial], {:type, :number}}, {[:scope], {:enum, [:local, :surface, :page, :region, :session, :viewer, :shared]}}]}
  """
  @spec new(map() | keyword()) :: {:ok, t()} | {:error, [Macaw.Layers.Fault.t(), ...]}
  def new(attrs) when is_list(attrs) do
    if Keyword.keyword?(attrs), do: new(Map.new(attrs)), else: {:error, [{[], {:type, :map}}]}
  end

  def new(%{} = attrs) when not is_struct(attrs) do
    unknown = for key <- Map.keys(attrs), key not in @keys, do: {[key], :unknown_key}
    {type, t} = type(Map.fetch(attrs, :type))
    {values, v} = values(Map.get(attrs, :values), type)
    {values_from, vf} = values_from(Map.get(attrs, :values_from), values)
    {multi, mu} = multi(attrs)
    {max, mx} = most(Map.get(attrs, :max), multi)
    shape = %{type: type, values: values, multi: multi, max: max}
    {initial, i} = initial(Map.get(attrs, :initial), shape, v)
    {scope, s} = scope(Map.get(attrs, :scope, :surface))

    {persist, p} = boolean(attrs, :persist)
    {snapshot, n} = boolean(attrs, :snapshot)
    {from, m} = from(Map.get(attrs, :from), attrs)
    {persist, snapshot} = if from, do: {false, false}, else: {persist, snapshot}

    case Macaw.Layers.Fault.sort(unknown ++ t ++ v ++ vf ++ mu ++ mx ++ i ++ s ++ p ++ n ++ m) do
      [] ->
        {:ok,
         %__MODULE__{
           type: type,
           values: values,
           values_from: values_from,
           multi: multi,
           max: max,
           initial: initial,
           scope: scope,
           persist: persist,
           snapshot: snapshot,
           from: from
         }}

      faults ->
        {:error, faults}
    end
  end

  def new(_other), do: {:error, [{[], {:type, :map}}]}

  # A mirror of an export (spec/03 §5.2): `{:export, surface, name}` of two names, and
  # with it no `initial`, no scope but `:surface`, and neither `persist` nor `snapshot`
  # given `true`, since its value is its export's.
  defp from(nil, _attrs), do: {nil, []}

  defp from({:export, surface, name}, attrs) do
    {s, n} = {Names.name(surface), Names.name(name)}

    if name?(s) and name?(n) do
      mirrored =
        for {key, refused?} <- [
              initial: Map.get(attrs, :initial) != nil,
              scope: Map.get(attrs, :scope, :surface) != :surface,
              persist: Map.get(attrs, :persist) == true,
              snapshot: Map.get(attrs, :snapshot) == true
            ],
            refused?,
            do: {[key], :mirrored}

      {{:export, s, n}, mirrored}
    else
      {nil, [{[:from], {:type, :export}}]}
    end
  end

  defp from(_other, _attrs), do: {nil, [{[:from], {:type, :export}}]}

  defp name?(name), do: is_binary(name) and Regex.match?(~r/\A[a-z][a-z0-9_]*\z/, name)

  # A boolean key, `true` unless given.
  defp boolean(attrs, key) do
    case Map.get(attrs, key, true) do
      boolean when is_boolean(boolean) -> {boolean, []}
      _other -> {true, [{[key], {:type, :boolean}}]}
    end
  end

  defp type(:error), do: {nil, [{[:type], :required}]}
  defp type({:ok, type}) when type in @types, do: {type, []}
  defp type({:ok, _other}), do: {nil, [{[:type], {:enum, @types}}]}

  defp values(nil, _type), do: {nil, []}
  defp values(_values, nil), do: {nil, []}

  defp values([_ | _] = values, type) do
    read = Enum.map(values, &literal(&1, type))

    cond do
      not Enum.all?(read, &Parameter.conforms?(type, &1)) ->
        {nil, [{[:values], {:type, {:list, type}}}]}

      (twice = read -- Enum.uniq(read)) != [] ->
        {nil, [{[:values], {:duplicate, hd(twice)}}]}

      true ->
        {read, []}
    end
  end

  defp values(_other, type), do: {nil, [{[:values], {:type, {:list, type}}}]}

  # Legal values from data (spec/03 §1.7): a source's name and a field's joined by `.`,
  # never beside a closed `values`.
  defp values_from(nil, _values), do: {nil, []}

  defp values_from(given, values) do
    cond do
      not (is_binary(given) and Regex.match?(@values_from, given)) ->
        {nil, [{[:values_from], {:type, :values_from}}]}

      values != nil ->
        {nil, [{[:values_from], :values_and_values_from}]}

      true ->
        {given, []}
    end
  end

  defp multi(attrs) do
    case Map.get(attrs, :multi, false) do
      multi when is_boolean(multi) -> {multi, []}
      _other -> {false, [{[:multi], {:type, :boolean}}]}
    end
  end

  # The most values a `multi` source holds: a positive integer, only beside `multi: true`.
  defp most(nil, _multi), do: {nil, []}
  defp most(max, true) when is_integer(max) and max > 0, do: {max, []}

  defp most(max, false) when is_integer(max) and max > 0,
    do: {nil, [{[:max], {:requires, :multi}}]}

  defp most(_other, _multi), do: {nil, [{[:max], {:type, :pos_integer}}]}

  # The initial value: judged against the type, and against the values when they hold.
  defp initial(nil, _shape, _v), do: {nil, []}

  # A page param's name is a page's (spec/06 §5): lower-case words joined by `_`.
  defp initial({:param, name}, _shape, _v) do
    spelled = Names.name(name)

    if is_binary(spelled) and Regex.match?(~r/\A[a-z][a-z0-9_]*\z/, spelled),
      do: {{:param, spelled}, []},
      else: {nil, [{[:initial], {:type, :name}}]}
  end

  defp initial({:host, key}, _shape, _v) do
    case Names.name(key) do
      name when is_binary(name) and name != "" -> {{:host, name}, []}
      _other -> {nil, [{[:initial], {:type, :name}}]}
    end
  end

  defp initial(_given, %{type: nil}, _v), do: {nil, []}

  # Values that failed are no bound to judge an initial by.
  defp initial(given, shape, v) do
    shape = if v != [], do: %{shape | values: nil}, else: shape

    case judge(struct(__MODULE__, shape), given) do
      {:ok, value} -> {value, []}
      {:error, reason} -> {nil, [{[:initial], reason}]}
    end
  end

  defp scope(scope) when scope in @scopes, do: {scope, []}
  defp scope(_other), do: {:surface, [{[:scope], {:enum, @scopes}}]}

  # An atom literal of a :category or :text source is read as its spelling.
  defp literal(value, type)
       when type in [:category, :text] and is_atom(value) and value not in [nil, true, false],
       do: Atom.to_string(value)

  defp literal(value, _type), do: value

  @doc """
  A value judged as this source's (spec/03 §1.5): `{:ok, value}`, `nil` for no value, a
  `:category` or `:text` atom read as its spelling; `{:error, {:type, type}}` for one not
  of the type, `{:error, {:not_allowed, value}}` for one outside `values`.

  A `multi` source's value is a list of distinct values of the type, each judged as a
  single one is, `[]` read as `nil`: a term that isn't a list is `{:error, {:type, {:list,
  type}}}`, as is a list holding a value not of the type; a value given twice `{:error,
  {:duplicate, value}}`; more than `max` values `{:error, {:limit, :max, max, count}}`.
  Whether a value is among a `values_from` source's current values is the request-time
  check's (spec/07 §2.2), never this one's.

      iex> source = %Macaw.State.Source{type: :category, values: ["asc", "desc"]}
      iex> Macaw.State.Source.judge(source, :desc)
      {:ok, "desc"}
      iex> Macaw.State.Source.judge(source, "up")
      {:error, {:not_allowed, "up"}}
      iex> Macaw.State.Source.judge(%Macaw.State.Source{type: :number}, "3")
      {:error, {:type, :number}}
  """
  @spec judge(t(), term()) :: {:ok, term()} | {:error, {:type, atom()} | {:not_allowed, term()}}
  def judge(%__MODULE__{}, nil), do: {:ok, nil}
  def judge(%__MODULE__{multi: true}, []), do: {:ok, nil}

  def judge(%__MODULE__{multi: true, type: type} = source, given) when is_list(given) do
    one = %{source | multi: false}

    judged =
      Enum.reduce_while(given, {:ok, []}, fn value, {:ok, acc} ->
        case judge(one, value) do
          {:ok, nil} ->
            {:halt, {:error, {:type, {:list, type}}}}

          {:ok, read} ->
            if read in acc,
              do: {:halt, {:error, {:duplicate, read}}},
              else: {:cont, {:ok, [read | acc]}}

          {:error, {:type, _type}} ->
            {:halt, {:error, {:type, {:list, type}}}}

          {:error, reason} ->
            {:halt, {:error, reason}}
        end
      end)

    case judged do
      {:ok, read} when source.max != nil and length(read) > source.max ->
        {:error, {:limit, :max, source.max, length(read)}}

      {:ok, read} ->
        {:ok, Enum.reverse(read)}

      error ->
        error
    end
  end

  def judge(%__MODULE__{multi: true, type: type}, _given), do: {:error, {:type, {:list, type}}}

  def judge(%__MODULE__{type: type, values: values}, given) do
    value = literal(given, type)

    cond do
      not Parameter.conforms?(type, value) -> {:error, {:type, type}}
      values != nil and value not in values -> {:error, {:not_allowed, value}}
      true -> {:ok, value}
    end
  end

  @doc """
  The entry as a document writes it (spec/03 §1.1): its map, the defaults left out.
  """
  @spec node(t()) :: map()
  def node(%__MODULE__{} = source) do
    %{type: source.type}
    |> put_unless(:values, source.values, nil)
    |> put_unless(:values_from, source.values_from, nil)
    |> put_unless(:multi, source.multi, false)
    |> put_unless(:max, source.max, nil)
    |> put_unless(:initial, source.initial, nil)
    |> put_unless(:scope, source.scope, :surface)
    |> put_unless(:persist, source.persist, true)
    |> put_unless(:snapshot, source.snapshot, true)
    |> put_unless(:from, source.from, nil)
  end

  defp put_unless(map, _key, default, default), do: map
  defp put_unless(map, key, value, _default), do: Map.put(map, key, value)
end
