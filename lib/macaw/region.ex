defmodule Macaw.Region do
  @moduledoc """
  A region's declaration (spec/06 §4): `%Macaw.Region{name, persistent}`, the least a
  persistent region needs before templates.

    * `name`, the region's name, lower-case words joined by `_`, as a surface's is; the
      instance of its content's `:region` state (spec/03 §2.1); required;
    * `persistent`, whether it survives live navigation between pages that share it
      (LiveView's sticky nested LiveView, macaw_live 04 §3); `false` by default.

  A template (spec/06 §2) carries its regions as `%Macaw.Region{}`s by name, the struct
  gaining a landmark role, `fillable`, a default collapse and default content, and writes
  each as `node/1` does; `persistent` keeps its meaning and its judgment.

  `kept/2` says what a surface instance in the region keeps across a change, and
  `Macaw.State.follow/3` gives the state it holds then: its state follows its scope.
  """

  alias Macaw.Layers.{Fault, Names}

  @enforce_keys [:name]
  defstruct name: nil, persistent: false

  @type t :: %__MODULE__{name: String.t(), persistent: boolean()}

  @type change :: :navigate | :refill

  @keys [:name, :persistent]
  @name ~r/\A[a-z][a-z0-9_]*\z/

  @doc """
  A region from a keyword list or a map with atom keys: `{:ok, region}` or every fault at
  once, by path. A missing `name` is `:required`, one that isn't a name `{:type, :name}`
  (an atom read as its spelling, no atom made); a `persistent` that isn't a boolean
  `{:type, :boolean}`; another key `:unknown_key`; what isn't a map `{[], {:type, :map}}`.

      iex> Macaw.Region.new(name: :sidebar, persistent: true)
      {:ok, %Macaw.Region{name: "sidebar", persistent: true}}
      iex> Macaw.Region.new(%{name: "Side Bar", persistent: "yes"})
      {:error, [{[:name], {:type, :name}}, {[:persistent], {:type, :boolean}}]}
  """
  @spec new(map() | keyword()) :: {:ok, t()} | {:error, [Fault.t(), ...]}
  def new(attrs) when is_list(attrs) do
    if Keyword.keyword?(attrs), do: new(Map.new(attrs)), else: {:error, [{[], {:type, :map}}]}
  end

  def new(%{} = attrs) when not is_struct(attrs) do
    unknown = for key <- Map.keys(attrs), key not in @keys, do: {[key], :unknown_key}

    {name, n} =
      case Map.fetch(attrs, :name) do
        :error ->
          {nil, [{[:name], :required}]}

        {:ok, given} ->
          spelled = Names.name(given)
          if name?(spelled), do: {spelled, []}, else: {nil, [{[:name], {:type, :name}}]}
      end

    {persistent, p} =
      case Map.get(attrs, :persistent, false) do
        boolean when is_boolean(boolean) -> {boolean, []}
        _other -> {false, [{[:persistent], {:type, :boolean}}]}
      end

    case Fault.sort(unknown ++ n ++ p) do
      [] -> {:ok, %__MODULE__{name: name, persistent: persistent}}
      faults -> {:error, faults}
    end
  end

  def new(_other), do: {:error, [{[], {:type, :map}}]}

  @doc """
  Whether a term is a region's name: a string of lower-case words joined by `_`.

      iex> Macaw.Region.name?("site_menu")
      true
      iex> Macaw.Region.name?("Site Menu")
      false
  """
  @spec name?(term()) :: boolean()
  def name?(name) when is_binary(name), do: Regex.match?(@name, name)
  def name?(_other), do: false

  @doc """
  The region as a document writes it: its map, `persistent` left out when `false`.
  `new/1` of it answers the region again.

      iex> Macaw.Region.node(%Macaw.Region{name: "main"})
      %{name: "main"}
  """
  @spec node(t()) :: map()
  def node(%__MODULE__{name: name, persistent: false}), do: %{name: name}
  def node(%__MODULE__{name: name, persistent: true}), do: %{name: name, persistent: true}

  @doc """
  The scopes a surface instance in the region keeps across a change (spec/06 §4), in
  `Macaw.State.scopes/0`'s order; every other held scope starts again at its initial
  values, then takes any value its owner holds when the instance joins it.

    * `:navigate`, a live navigation to a page sharing the region: a persistent region
      keeps everything but `:page`, which is the new page's; another keeps only what an
      owner outside the page holds, `:session`, `:viewer` and `:shared`.
    * `:refill`, a layer filling the region with different content, and the old content
      returning: `:surface` and `:region` state is gone with the content, and `:page`,
      `:session`, `:viewer` and `:shared` return with the instance.

  A change that is neither is a wrong call.

      iex> Macaw.Region.kept(%Macaw.Region{name: "sidebar", persistent: true}, :refill)
      [:page, :session, :viewer, :shared]
  """
  @spec kept(t(), change()) :: [atom(), ...]
  def kept(%__MODULE__{persistent: true}, :navigate),
    do: [:surface, :region, :session, :viewer, :shared]

  def kept(%__MODULE__{persistent: false}, :navigate), do: [:session, :viewer, :shared]
  def kept(%__MODULE__{}, :refill), do: [:page, :session, :viewer, :shared]
end
