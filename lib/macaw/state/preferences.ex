defmodule Macaw.State.Preferences do
  @moduledoc """
  The viewer's preferences, standard state sources every surface holds (spec/03 §1.7.3):
  `theme`, `zone`, `units` and `shortcuts`. They live at `:viewer` scope when the host
  knows the viewer (`Macaw.State.new/2`'s `instances:` gives `:viewer`) and at `:session`
  otherwise, and they reach every component in its context, so one person's unit system
  follows them across every component on every page they visit.

    * `theme`, the name of the theme the page renders in: a name, or `nil`, the host's
      default; the host swaps the root's theme class and gives the theme it names as
      `theme:` (spec/11);
    * `zone`, a time zone name (`"Europe/Paris"`), `"Etc/UTC"` by default;
    * `units`, a unit system, one of `Macaw.Format.Quantity.systems/0`, `:as_posted` by
      default, given as the atom or its spelling;
    * `shortcuts`, the page shortcuts the viewer has remapped or turned off, a map of an
      action's name to its key, or `false` for off (the page-shortcut registry, spec/10),
      `%{}` by default.

  Each is judged by its kind:

      iex> Macaw.State.Preferences.judge("units", "metric")
      {:ok, :metric}
      iex> Macaw.State.Preferences.judge("zone", "")
      {:error, {:type, :zone}}
  """

  alias Macaw.Base.Names

  @names ~w(shortcuts theme units zone)
  @defaults %{"theme" => nil, "zone" => "Etc/UTC", "units" => :as_posted, "shortcuts" => %{}}
  @zone ~r{\A[A-Za-z][A-Za-z0-9_+\-]*(/[A-Za-z0-9_+\-]+)*\z}
  @name ~r/\A[a-z][a-z0-9_]*\z/

  @doc "The preferences' names, in name order."
  @spec names() :: [String.t(), ...]
  def names, do: @names

  @doc "Each preference's value before the viewer chooses one, by name."
  @spec defaults() :: %{String.t() => term()}
  def defaults, do: @defaults

  @doc """
  The scope the preferences live at (spec/03 §2.1): `:viewer` when the host gives the
  viewer's instance, `:session` otherwise.
  """
  @spec scope(%{atom() => String.t() | nil}) :: :viewer | :session
  def scope(%{viewer: viewer}) when is_binary(viewer), do: :viewer
  def scope(_instances), do: :session

  @doc """
  A preference's value judged (spec/03 §1.7.3): `{:ok, value}`, `nil` its default, or
  `{:error, reason}`: a theme that isn't a name `{:type, :name}`, a zone that isn't a zone's
  name `{:type, :zone}`, units not a system `{:enum, systems}`, and shortcuts that aren't a
  map of names to a key or `false` `{:type, :shortcuts}`.
  """
  @spec judge(String.t(), term()) :: {:ok, term()} | {:error, term()}
  def judge(name, nil) when name in @names, do: {:ok, Map.fetch!(@defaults, name)}

  def judge("theme", theme) do
    spelled = Names.name(theme)

    if is_binary(spelled) and Regex.match?(@name, spelled),
      do: {:ok, spelled},
      else: {:error, {:type, :name}}
  end

  def judge("zone", zone) do
    if is_binary(zone) and Regex.match?(@zone, zone),
      do: {:ok, zone},
      else: {:error, {:type, :zone}}
  end

  def judge("units", units) do
    systems = Macaw.Format.Quantity.systems()
    spelled = Names.name(units)

    case Enum.find(systems, &(Atom.to_string(&1) == spelled)) do
      nil -> {:error, {:enum, systems}}
      system -> {:ok, system}
    end
  end

  def judge("shortcuts", %{} = shortcuts) when not is_struct(shortcuts) do
    read =
      Enum.reduce_while(shortcuts, {:ok, %{}}, fn {action, key}, {:ok, acc} ->
        action = Names.name(action)

        if is_binary(action) and Regex.match?(@name, action) and
             (key == false or (is_binary(key) and key != "")),
           do: {:cont, {:ok, Map.put(acc, action, key)}},
           else: {:halt, :error}
      end)

    case read do
      {:ok, map} -> {:ok, map}
      :error -> {:error, {:type, :shortcuts}}
    end
  end

  def judge("shortcuts", _other), do: {:error, {:type, :shortcuts}}

  @doc false
  # A preference as text (spec/03 §3.2): a theme, a zone and units their text, shortcuts a
  # map of each action to its key, `""` for off.
  @spec write(String.t(), term()) :: {:ok, String.t() | map()}
  def write("units", units), do: {:ok, Atom.to_string(units)}

  def write("shortcuts", shortcuts),
    do:
      {:ok,
       Map.new(shortcuts, fn {action, key} -> {action, if(key == false, do: "", else: key)} end)}

  def write(_name, text), do: {:ok, text}

  @doc false
  # Text read back into a preference, judged: `{:ok, value}` or `:error`.
  @spec read(String.t(), term()) :: {:ok, term()} | :error
  def read("shortcuts", %{} = map) do
    if Enum.all?(map, fn {_action, key} -> is_binary(key) end) do
      read = Map.new(map, fn {action, key} -> {action, if(key == "", do: false, else: key)} end)

      case judge("shortcuts", read) do
        {:ok, value} -> {:ok, value}
        {:error, _reason} -> :error
      end
    else
      :error
    end
  end

  def read("shortcuts", _other), do: :error

  def read(name, text) when is_binary(text) do
    case judge(name, text) do
      {:ok, value} -> {:ok, value}
      {:error, _reason} -> :error
    end
  end

  def read(_name, _other), do: :error

  @doc """
  The preferences a component's context carries (spec/03 §1.7.3), from a state's values:
  `%{zone, units, shortcuts}`, as `Macaw.Component.Context` takes them.
  """
  @spec context(map()) :: %{zone: String.t(), units: atom(), shortcuts: map()}
  def context(values) do
    %{
      zone: Map.get(values, "zone") || "Etc/UTC",
      units: Map.get(values, "units") || :as_posted,
      shortcuts: Map.get(values, "shortcuts") || %{}
    }
  end
end
