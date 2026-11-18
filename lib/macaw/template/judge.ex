defmodule Macaw.Template.Judge do
  @moduledoc false
  # The judgments a region, a template and a layer share (spec/06 §2.1–§2.3): one place
  # judges a region's key, a layout and a name, so a layer's change to a region is judged
  # exactly as the region it lands in is.

  alias Macaw.Layers.Names
  alias Macaw.Layout.Areas

  @roles [:banner, :navigation, :main, :complementary, :contentinfo, :search, :form, :region]
  @collapses [:stack, :drawer, :hide, :none]
  @breakpoints [:sm, :md, :lg, :xl]
  @name ~r/\A[a-z][a-z0-9_]*\z/
  @class ~r/\A[a-z][a-z0-9_-]*\z/

  # A region's keys other than its name, with their defaults.
  @defaults [
    persistent: false,
    role: :region,
    label: nil,
    fillable: false,
    hidden: false,
    collapse: :stack,
    breakpoint: :md,
    content: [],
    classes: [],
    kinds: nil
  ]

  def roles, do: @roles
  def collapses, do: @collapses
  def breakpoints, do: @breakpoints
  def defaults, do: @defaults
  def region_keys, do: Keyword.keys(@defaults)

  # A name: a string of lower-case words joined by `_`, an atom read as its spelling.
  def name(given) do
    spelled = Names.name(given)
    if name?(spelled), do: {:ok, spelled}, else: :error
  end

  def name?(name) when is_binary(name), do: Regex.match?(@name, name)
  def name?(_other), do: false

  def class?(class) when is_binary(class),
    do: Regex.match?(@class, class) and not String.starts_with?(class, "mw-")

  def class?(_other), do: false

  # One of a set of atoms, given as the atom or its spelling; no atom is made.
  def enum(given, set) do
    spelled = Names.name(given)

    case Enum.find(set, &(Atom.to_string(&1) == spelled)) do
      nil -> {:error, [{[], {:enum, set}}]}
      atom -> {:ok, atom}
    end
  end

  # A region's key judged: `{:ok, value}` or its faults by path from the key.
  def region_key(:persistent, v), do: boolean(v)
  def region_key(:fillable, v), do: boolean(v)
  def region_key(:hidden, v), do: boolean(v)
  def region_key(:role, v), do: enum(v, @roles)
  def region_key(:collapse, v), do: enum(v, @collapses)
  def region_key(:breakpoint, v), do: enum(v, @breakpoints)
  def region_key(:label, nil), do: {:ok, nil}
  def region_key(:label, v) when is_binary(v) and v != "", do: {:ok, v}
  def region_key(:label, _v), do: {:error, [{[], {:type, :label}}]}

  def region_key(:content, v) when is_list(v) do
    each(v, fn
      {:surface, name} -> surface(name)
      %{surface: name} = entry when map_size(entry) == 1 -> surface(name)
      name -> surface(name)
    end)
  end

  def region_key(:content, _v), do: {:error, [{[], {:type, :content}}]}

  def region_key(:classes, v) when is_list(v) do
    each(v, fn class ->
      if class?(class), do: {:ok, class}, else: {:error, {:type, :class}}
    end)
  end

  def region_key(:classes, _v), do: {:error, [{[], {:type, :classes}}]}
  def region_key(:kinds, nil), do: {:ok, nil}

  def region_key(:kinds, [_ | _] = v) do
    kinds = Macaw.Component.kinds()

    each(v, fn kind ->
      case enum(kind, kinds) do
        {:ok, kind} -> {:ok, kind}
        {:error, _} -> {:error, {:enum, kinds}}
      end
    end)
  end

  def region_key(:kinds, _v), do: {:error, [{[], {:type, :kinds}}]}

  defp surface(name) do
    case name(name) do
      {:ok, spelled} -> {:ok, spelled}
      :error -> {:error, {:type, :surface}}
    end
  end

  defp boolean(v) when is_boolean(v), do: {:ok, v}
  defp boolean(_v), do: {:error, [{[], {:type, :boolean}}]}

  # Every entry of a list judged, the faults at their index.
  defp each(list, judge) do
    {values, faults} =
      list
      |> Enum.with_index()
      |> Enum.reduce({[], []}, fn {entry, i}, {values, faults} ->
        case judge.(entry) do
          {:ok, value} -> {[value | values], faults}
          {:error, reason} -> {values, [{[i], reason} | faults]}
        end
      end)

    case faults do
      [] -> {:ok, Enum.reverse(values)}
      faults -> {:error, Enum.reverse(faults)}
    end
  end

  # A region's changes, every key but `name` judged: `{changes, faults}` by path from it.
  def changes(given) do
    Enum.reduce(given, {%{}, []}, fn {key, value}, {changes, faults} ->
      if key in region_keys() do
        case region_key(key, value) do
          {:ok, judged} -> {Map.put(changes, key, judged), faults}
          {:error, more} -> {changes, faults ++ for({p, r} <- more, do: {[key | p], r})}
        end
      else
        {changes, faults ++ [{[key], :unknown_key}]}
      end
    end)
  end

  # A layout: `:stack`, or `{:areas, options}` the areas layout judges. `{:ok, layout}`
  # or its faults by path from the template.
  def layout(layout) do
    case {layout, Macaw.Layout.split(layout)} do
      {{_name, _options}, {:ok, {"areas", options}}} ->
        Areas.options(options)
        |> then(fn
          {:ok, options} -> {:ok, {:areas, options}}
          {:error, faults} -> {:error, faults}
        end)

      {_name, {:ok, {"stack", options}}} when options == %{} ->
        {:ok, :stack}

      _other ->
        {:error, [{[:layout], {:type, :layout}}]}
    end
  end

  # A map or a keyword list, read as a map; anything else is `:error`.
  def map(%{} = map) when not is_struct(map), do: {:ok, map}

  def map(list) when is_list(list) do
    if Keyword.keyword?(list), do: {:ok, Map.new(list)}, else: :error
  end

  def map(_other), do: :error
end
