defmodule Macaw.State do
  @moduledoc """
  The state of one validated surface (spec/03 §1.5): the value of each of its state
  sources, its declared ones and the two standard ones, `selection` and `window`.

  A pure value: it holds no process, no clock and no reference to a host, so two states
  built from equal inputs are equal. A host builds one with `new/2` and renders at it by
  giving it to `Macaw.Surface.show/2`, `fetch/2` or `render/3` as `state:`.

  A surface's declared state sources are `Macaw.State.Source`s.
  """

  alias Macaw.Layers.{Fault, Names}
  alias Macaw.State.{Bound, Source}
  alias Macaw.Surface.Validated

  @standard ~w(selection window)

  @enforce_keys [:surface, :declared, :values]
  defstruct [:surface, :declared, :values]

  @typedoc """
  A surface's state: `surface` its surface's name, `declared` its declared state sources by
  name, and `values` every state source's value by name.
  """
  @type t :: %__MODULE__{
          surface: String.t(),
          declared: %{String.t() => Source.t()},
          values: %{String.t() => term()}
        }

  @doc """
  The state of a validated surface at every state source's initial value (spec/03 §1.5):
  `{:ok, state}`, or every fault at once, by path.

  `opts`: `host:`, the host's values for the `{:host, key}` initials, a map of name to
  value, `%{}` by default. Its faults, each at `[:state, name, :initial]`: a key the host
  doesn't give, `{:missing_host, key}`; a value not of the type, `{:type, type}`; a value
  outside `values`, `{:not_allowed, value}`. An initial value bound into a request param
  that the source's declared param refuses is the param's faults at `[:cells, cell, :slots,
  slot, :params | path]` (a source shorthand's at `[:cells, cell, :params | path]`). Opts
  that aren't a keyword list are `{[], {:type, :keyword}}`, an unknown opt `{[key],
  :unknown_key}`, and a `host:` that isn't a map `{[:host], {:type, :map}}`.
  """
  @spec new(Validated.t(), keyword()) :: {:ok, t()} | {:error, [Fault.t(), ...]}
  def new(validated, opts \\ [])

  def new(%Validated{} = validated, opts) when is_list(opts) do
    if Keyword.keyword?(opts),
      do: built(validated, opts),
      else: {:error, [{[], {:type, :keyword}}]}
  end

  def new(%Validated{}, _opts), do: {:error, [{[], {:type, :keyword}}]}

  defp built(validated, opts) do
    unknown = for {key, _value} <- opts, key != :host, do: {[key], :unknown_key}

    {host, h} =
      case Keyword.get(opts, :host, %{}) do
        %{} = host when not is_struct(host) ->
          {Map.new(host, fn {key, value} -> {Names.name(key), value} end), []}

        _other ->
          {%{}, [{[:host], {:type, :map}}]}
      end

    declared = validated.surface.state

    {values, initial} =
      Enum.reduce(declared, {%{}, []}, fn {name, source}, {values, faults} ->
        case initial(source, host) do
          {:ok, value} -> {Map.put(values, name, value), faults}
          {:error, reason} -> {values, [{[:state, name, :initial], reason} | faults]}
        end
      end)

    values = Map.merge(Map.new(@standard, &{&1, nil}), values)
    params = Bound.param_faults(validated, values, Map.keys(values))

    case Fault.sort(unknown ++ h ++ initial ++ params) do
      [] ->
        {:ok, %__MODULE__{surface: validated.surface.name, declared: declared, values: values}}

      faults ->
        {:error, faults}
    end
  end

  defp initial(%Source{initial: {:host, key}} = source, host) do
    case Map.fetch(host, key) do
      {:ok, value} -> Source.judge(source, value)
      :error -> {:error, {:missing_host, key}}
    end
  end

  defp initial(%Source{initial: initial}, _host), do: {:ok, initial}

  @doc """
  A state source's value: `{:ok, value}`, or `:error` for a name the surface has no state
  source by.
  """
  @spec get(t(), String.t()) :: {:ok, term()} | :error
  def get(%__MODULE__{values: values}, name), do: Map.fetch(values, name)

  @doc "Every state source's value, by name."
  @spec values(t()) :: %{String.t() => term()}
  def values(%__MODULE__{values: values}), do: values

  @doc false
  # The state a call renders at (spec/06 §3.5–§3.7): the one given, which must be of this
  # surface, or every source at its initial value. `{:ok, state}` or its faults at `[:state]`.
  @spec resolve(Validated.t(), term()) :: {:ok, t()} | {:error, [Fault.t(), ...]}
  def resolve(%Validated{} = validated, nil), do: new(validated)

  def resolve(%Validated{surface: surface}, %__MODULE__{} = state) do
    if state.surface == surface.name and state.declared == surface.state,
      do: {:ok, state},
      else: {:error, [{[:state], {:surface_mismatch, state.surface}}]}
  end

  def resolve(%Validated{}, _other), do: {:error, [{[:state], {:type, :state}}]}

  @doc """
  The five fields of an event an action may read (spec/03 §1.3), each with `:name` where
  the path takes a name: the event's value, an entry of a map value, its identity, a
  field of a map identity, and a field of its row.

      iex> Macaw.State.event_paths()
      [{:event, :value}, {:event, [:value, :name]}, {:event, :identity},
       {:event, [:identity, :name]}, {:event, [:row, :name]}]
  """
  @spec event_paths() :: [{:event, atom() | [atom()]}, ...]
  def event_paths do
    [
      {:event, :value},
      {:event, [:value, :name]},
      {:event, :identity},
      {:event, [:identity, :name]},
      {:event, [:row, :name]}
    ]
  end

  @doc """
  An event path as an action holds it: `{:ok, path}`, its key or field a name read as its
  spelling, or `:error` for a term that is none of the five.

      iex> Macaw.State.event_path({:event, [:value, :sort]})
      {:ok, {:event, [:value, "sort"]}}
      iex> Macaw.State.event_path({:event, :row})
      :error
  """
  @spec event_path(term()) :: {:ok, {:event, atom() | [atom() | String.t()]}} | :error
  def event_path({:event, word}) when word in [:value, :identity], do: {:ok, {:event, word}}

  def event_path({:event, [word, key]}) when word in [:value, :identity, :row] do
    case Macaw.Layers.Names.name(key) do
      name when is_binary(name) and name != "" -> {:ok, {:event, [word, name]}}
      _other -> :error
    end
  end

  def event_path(_other), do: :error

  @doc """
  The standard state sources' names (spec/03 §1.2): `selection` and `window`, which exist
  on every surface undeclared. Their types are macaw_component's
  (`Macaw.Component.State.standard/0`).
  """
  @spec standard() :: [String.t(), ...]
  def standard, do: @standard

  @doc "A standard state source's type: `:identity` for `selection`, `:window` for `window`."
  @spec standard_type(String.t()) :: atom()
  def standard_type(name) when name in @standard do
    [type] = Map.fetch!(Macaw.Component.State.standard(), name)
    type
  end
end
