defmodule Macaw.Overlay.Policy do
  @moduledoc """
  The host's say over one source's overlay (spec/13 §3.1, #453): who may change its rows,
  how a row is judged, where the changes are held and how many. The host knows the viewer
  and the source, so the policy is the host's, given to `Macaw.State.new/2` as
  `overlays:` by source name, as it binds the source itself; a document never says it.

    * **`rules:`** (required), the host's row rules: a function of one row, a map of each
      field to its value, answering `:ok` or `{:error, faults}`, each `{[field | path],
      reason}`; a reason that is text is shown as it is, at its field. It is called only
      with a row of the schema's types, after macaw's own checks pass.
    * **`write:`** (required), whether this viewer may change the rows, a boolean: the
      host judges its viewer once, as it builds the visit's state. `false` offers no form
      and no remove control, and a change sent by hand is `:forbidden`.
    * **`held:`**, where the changes live: `:visit` (the default), in the visit's state
      alone, gone on reload, carried between requests with no socket by the page's own
      forms; or `:session`, also kept by the host's session persistence
      (`Macaw.State.Persistence.Session`), surviving reloads within the session. A URL
      never carries an overlay.
    * **`filters:`**, how the source's request params select rows, so the rows the visitor
      added answer a request as the source's do: each param the source declares, mapped
      to the field it selects by equality, or to `nil` for a param that selects no rows;
      `%{}` by default.
    * **`max:`**, the most changes the overlay holds, added and removed rows together, a
      positive integer, `100` by default.

  Set wrong, it fails loudly: `new/1` answers every fault by key, and `Macaw.State.new/2`
  refuses a policy missing for an overlaid source, one given for a source the surface
  doesn't overlay, and `filters:` that leave a declared param out or name a field the
  schema lacks.

      iex> {:ok, policy} = Macaw.Overlay.Policy.new(rules: fn _row -> :ok end, write: true)
      iex> {policy.held, policy.max}
      {:visit, 100}
      iex> Macaw.Overlay.Policy.new(write: "yes", held: :disk)
      {:error, [{[:held], {:enum, [:visit, :session]}}, {[:rules], :required}, {[:write], {:type, :boolean}}]}
  """

  alias Macaw.Layers.Fault

  @enforce_keys [:rules, :write]
  defstruct [:rules, :write, held: :visit, filters: %{}, max: 100]

  @type t :: %__MODULE__{
          rules: (map() -> :ok | {:error, [Fault.t()]}),
          write: boolean(),
          held: :visit | :session,
          filters: %{String.t() => String.t() | nil},
          max: pos_integer()
        }

  @keys [:rules, :write, :held, :filters, :max]
  @held [:visit, :session]

  @doc """
  A policy of the keys given: `{:ok, policy}`, or every fault at once, by key: a key none
  of the five, `:unknown_key`; `rules` missing, `:required`, or not a function of one
  argument, `:not_a_function`; `write` missing, `:required`, or not a boolean, `{:type,
  :boolean}`; `held` neither `:visit` nor `:session`, `{:enum, [:visit, :session]}`;
  `filters` not a map of names to names or `nil`, `{:type, :map}` or `{:type, :name}` at
  its key; `max` not a positive integer, `{:type, :pos_integer}`. Opts that aren't a
  keyword list are `{[], {:type, :keyword}}`.
  """
  @spec new(term()) :: {:ok, t()} | {:error, [Fault.t(), ...]}
  def new(%__MODULE__{} = policy), do: {:ok, policy}

  def new(opts) when is_list(opts) do
    if Keyword.keyword?(opts) do
      faults =
        for({key, _value} <- opts, key not in @keys, do: {[key], :unknown_key}) ++
          rules(Keyword.fetch(opts, :rules)) ++
          write(Keyword.fetch(opts, :write)) ++
          held(Keyword.get(opts, :held, :visit)) ++
          filters(Keyword.get(opts, :filters, %{})) ++
          max(Keyword.get(opts, :max, 100))

      case Fault.sort(faults) do
        [] -> {:ok, struct!(__MODULE__, Keyword.take(opts, @keys))}
        all -> {:error, all}
      end
    else
      {:error, [{[], {:type, :keyword}}]}
    end
  end

  def new(_other), do: {:error, [{[], {:type, :keyword}}]}

  defp rules(:error), do: [{[:rules], :required}]
  defp rules({:ok, fun}) when is_function(fun, 1), do: []
  defp rules({:ok, _other}), do: [{[:rules], :not_a_function}]

  defp write(:error), do: [{[:write], :required}]
  defp write({:ok, write}) when is_boolean(write), do: []
  defp write({:ok, _other}), do: [{[:write], {:type, :boolean}}]

  defp held(held) when held in @held, do: []
  defp held(_other), do: [{[:held], {:enum, @held}}]

  defp filters(%{} = filters) when not is_struct(filters) do
    for {param, field} <- filters,
        fault <- filter(param, field),
        do: fault
  end

  defp filters(_other), do: [{[:filters], {:type, :map}}]

  defp filter(param, field) when is_binary(param) and param != "" and is_nil(field), do: []

  defp filter(param, field)
       when is_binary(param) and param != "" and is_binary(field) and field != "",
       do: []

  defp filter(param, _field) when is_binary(param) and param != "",
    do: [{[:filters, param], {:type, :name}}]

  defp filter(param, _field), do: [{[:filters, param], {:type, :name}}]

  defp max(max) when is_integer(max) and max > 0, do: []
  defp max(_other), do: [{[:max], {:type, :pos_integer}}]
end
