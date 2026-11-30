defmodule Macaw.Surface do
  @moduledoc """
  A surface: a reusable composed unit of cells, laid out by its layout (spec/06 §3.1,
  §3.3), the 12-column grid by default.

      {:ok, surface} =
        Macaw.Surface.new(
          name: "service_overview",
          title: "Service overview",
          cells: %{
            "latency" => %{component: "macaw.table", place: %{x: 0, y: 0, w: 6, h: 4},
                           slots: %{"rows" => %{source: "latency"}}}
          }
        )

  A surface is a document whose value is a term, read from JSON through the kernel's gates
  and stacked as a fragment:

    * its value is `%{version: v, surface: node}` (`to_map/1`), judged as terms by
      `from_map/1`; its settings and params are the terms they are, checked against the
      component's and the sources' parameter types by `validate/3`;
    * the JSON form, `{"$version": v, "surface": {…}}`, is an adapter at the edge:
      `to_json/1` writes it, refusing at its path a value JSON can't hold, and `from_json/2`
      reads it back through every gate (the version, the limits, the migration), then
      `new/1`;
    * as a fragment type, `cells`, `state` and `links` are each a `:union` by name and
      every other key an `:override`, so a layer adds or replaces cells, state sources and
      links by name and overrides the title.

  A surface may declare state sources (`state:`, each a `Macaw.State.Source`), and its
  cells bind settings, request params and slots to them (`{:state, name}`) and set them
  from their components' events (`actions:`) (spec/03 §1.1, §1.3, §1.4). Its `variables:`
  are parameters, each held as a state source of its name (spec/03 §1.7.2). Its `links:` say
  which differently named identity fields are one identity, each field to its canonical
  name, so a `selection` written in one source's field is read in another's (spec/03 §7).
  Its `exports:` name the state it makes public, each a path to state, and a cell's
  `exports:` its own; another surface reads one only through a mirror, a state source
  declaring `from: {:export, surface, name}` (spec/03 §5). A surface with no state and no links is the value, and writes the document, it always
  did.

  Names are strings, an atom read as its spelling; no atom is made from a document.
  """

  @behaviour Macaw.Layers.Document
  @behaviour Macaw.Base.Version
  @behaviour Macaw.Layers.Form
  @behaviour Macaw.Layers.Fragment

  import Kernel, except: [node: 1]

  alias Macaw.Base.{Fault, Names, Version}
  alias Macaw.Layers.{Document, Form, Url}
  alias Macaw.Layout
  alias Macaw.Layers.Color.Form, as: ColorForm
  alias Macaw.State.Source, as: StateSource
  alias Macaw.Surface.{Cell, Words}

  @enforce_keys [:name, :cells]
  defstruct name: nil,
            title: nil,
            layout: :grid,
            cells: %{},
            state: %{},
            variables: %{},
            links: %{},
            exports: %{},
            colors: %{}

  @type t :: %__MODULE__{
          name: String.t(),
          title: String.t() | nil,
          layout: Macaw.Layout.spec(),
          cells: %{String.t() => Cell.t()},
          state: %{String.t() => StateSource.t()},
          links: %{String.t() => String.t()},
          exports: %{String.t() => String.t()},
          colors: %{String.t() => %{String.t() => term()}}
        }

  @keys [:name, :title, :layout, :cells, :state, :variables, :links, :exports, :colors]
  @name ~r/\A[a-z][a-z0-9_]*\z/

  @doc """
  A surface in its short code form (spec/06 §3.8): its name, then its keys, each cell
  `{component, opts}` with `opts` the rest of the cell's keys, in a list, so the cells
  take their order and their names from it. It is `new/1` of the same keys, and the
  surface it answers is equal to the one written out.

      iex> {:ok, short} = Macaw.Surface.build("status", cells: [{"macaw.table", source: "services"}])
      iex> Macaw.Surface.new(
      ...>   name: "status",
      ...>   layout: {:stack, order: ["table_services"]},
      ...>   cells: %{"table_services" => %{component: "macaw.table", source: "services"}}
      ...> ) == {:ok, short}
      true
  """
  @spec build(String.t() | atom(), keyword()) :: {:ok, t()} | {:error, [Fault.t(), ...]}
  def build(name, opts \\ []) when is_list(opts) do
    {cells, opts} = Keyword.pop(opts, :cells)
    new([name: name, cells: build_cells(cells)] ++ opts)
  end

  @doc "`build/2`, or an `ArgumentError` naming every fault: a surface written in code."
  @spec build!(String.t() | atom(), keyword()) :: t()
  def build!(name, opts \\ []) do
    case build(name, opts) do
      {:ok, surface} ->
        surface

      {:error, faults} ->
        raise ArgumentError,
              "the surface can't be built:\n" <>
                Enum.map_join(faults, "\n", fn fault ->
                  "  " <> Fault.format(fault, words: &Macaw.Layers.Words.words/1)
                end)
    end
  end

  defp build_cells(cells) when is_list(cells) do
    Enum.map(cells, fn
      {component, opts} when is_list(opts) -> Map.new([{:component, component} | opts])
      {component, opts} when is_map(opts) -> Map.put(opts, :component, component)
      component when is_binary(component) or is_atom(component) -> %{component: component}
      other -> other
    end)
  end

  defp build_cells(other), do: other

  @doc """
  A surface from a keyword list or a map with atom keys: `{:ok, surface}` or every fault
  at once, by path from the surface, in the kernel's order.
  """
  @spec new(keyword() | map()) :: {:ok, t()} | {:error, [Fault.t(), ...]}
  def new(attrs) when is_list(attrs) do
    if Keyword.keyword?(attrs),
      do: new(Map.new(attrs)),
      else: {:error, [{[], {:type, :map}}]}
  end

  def new(%{} = attrs) when not is_struct(attrs) do
    unknown = for key <- Map.keys(attrs), key not in @keys, do: {[key], :unknown_key}
    {name, n} = name(Map.get(attrs, :name))
    {title, t} = title(Map.get(attrs, :title))
    {given, order, o} = listed(Map.get(attrs, :cells))
    # A list none of whose entries could be named has only their faults (#233): there are
    # no cells to place, and the list wasn't empty.
    unnamed? = o != [] and given == %{}

    {layout_given, d} =
      if unnamed?,
        do: {Map.get(attrs, :layout, :grid), []},
        else: placement(Map.get(attrs, :layout), given, order)

    {layout, module, l} = layout(layout_given)
    {cells, c} = if unnamed?, do: {%{}, []}, else: cells(given, if(d == [], do: module))
    {state, st} = state(Map.get(attrs, :state, %{}), Map.keys(cells))
    {variables, va} = Macaw.Surface.Variables.build(Map.get(attrs, :variables, %{}), state)
    {links, k} = Macaw.Surface.Links.new(Map.get(attrs, :links, %{}))
    {exports, e} = Macaw.Surface.Exports.new(Map.get(attrs, :exports, %{}), [:exports], true)
    {_all, twice} = Macaw.Surface.Exports.all(exports, cells)
    {colors, co} = Macaw.Surface.Colors.new(Map.get(attrs, :colors, %{}))

    case Fault.sort(unknown ++ n ++ t ++ o ++ d ++ l ++ c ++ st ++ va ++ k ++ e ++ twice ++ co) do
      [] ->
        {:ok,
         %__MODULE__{
           name: name,
           title: title,
           layout: layout,
           cells: cells,
           state: state,
           variables: variables,
           links: links,
           exports: exports,
           colors: colors
         }}

      faults ->
        {:error, faults}
    end
  end

  def new(_other), do: {:error, [{[], {:type, :map}}]}

  defp name(nil), do: {nil, [{[:name], :required}]}

  defp name(name) do
    spelled = Names.name(name)

    if is_binary(spelled) and Regex.match?(@name, spelled),
      do: {spelled, []},
      else: {nil, [{[:name], {:type, :name}}]}
  end

  defp title(nil), do: {nil, []}
  defp title(title) when is_binary(title) and title != "", do: {title, []}
  defp title(_other), do: {nil, [{[:title], {:type, :string}}]}

  # The surface's state sources by name (spec/03 §1.1), each built by
  # `Macaw.State.Source.new/1`, every fault at `[:state, name | path]`. The standard names
  # exist undeclared, so declaring one is `{:standard, name}`. A cell-qualified name,
  # `<cell>.<param>`, is a cell's own state (§1.3), so its cell must be one of the surface's.
  defp state(%{} = state, cells) when not is_struct(state) do
    # Faults are gathered newest first and reversed once, so the pass is linear.
    {sources, faults} =
      Enum.reduce(state, {%{}, []}, fn {name, entry}, {acc, faults} ->
        spelled = Names.name(name)
        qualified = qualified(spelled)

        cond do
          not (is_binary(spelled) and (Regex.match?(@name, spelled) or qualified != nil)) ->
            {acc, [{[:state, name], {:type, :name}} | faults]}

          qualified != nil and elem(qualified, 0) not in cells ->
            {acc, [{[:state, spelled], {:unknown_cell, elem(qualified, 0)}} | faults]}

          spelled in Macaw.State.standard() or spelled in Macaw.State.preferences() ->
            {acc, [{[:state, spelled], {:standard, spelled}} | faults]}

          true ->
            case StateSource.new(entry) do
              {:ok, source} ->
                {Map.put(acc, spelled, source), faults}

              {:error, more} ->
                {acc,
                 prepend(
                   for({path, reason} <- more, do: {[:state, spelled | path], reason}),
                   faults
                 )}
            end
        end
      end)

    {sources, Enum.reverse(faults)}
  end

  defp state(_other, _cells), do: {%{}, [{[:state], {:type, :map}}]}

  # `more` onto a list held newest first, so one `Enum.reverse/1` at the end gives `more`
  # in its own order after everything before it.
  defp prepend(more, reversed), do: Enum.reverse(more, reversed)

  defp qualified(name) when is_binary(name) do
    with [cell, param] <- String.split(name, "."),
         true <- Regex.match?(@name, cell) and Regex.match?(@name, param) do
      {cell, param}
    else
      _other -> nil
    end
  end

  defp qualified(_other), do: nil

  @doc false
  # Whether a cell's name is its derived base numbered (`table_services_2`, §3.2): the
  # name a second cell of the same component and source is given in a list, which swaps
  # with the first when the list is reordered. Judged on the spelling, since a document
  # holds the same name however it was written.
  @spec numbered?(String.t(), Cell.t()) :: boolean()
  def numbered?(name, %Cell{} = cell) do
    source =
      case {cell.source, Map.values(cell.slots)} do
        {%{source: source}, _slots} when is_binary(source) -> source
        {nil, [%{source: source}]} when is_binary(source) -> source
        _other -> nil
      end

    base = Enum.join(Enum.reject([last_word(cell.component), source], &is_nil/1), "_")
    prefix = base <> "_"

    # The base, an underscore and one or more ASCII digits, compiling no regex per cell.
    String.starts_with?(name, prefix) and
      digits?(binary_part(name, byte_size(prefix), byte_size(name) - byte_size(prefix)))
  end

  defp digits?(<<>>), do: false
  defp digits?(rest), do: all_digits?(rest)

  defp all_digits?(<<>>), do: true
  defp all_digits?(<<d, rest::binary>>) when d in ?0..?9, do: all_digits?(rest)
  defp all_digits?(_other), do: false

  # The layout as the surface holds it, the built-in layout that judges its places now
  # (nil for one only a registry knows, judged at validation), and its faults. The grid
  # with no options is `:grid`, as it always was; a built-in layout with options holds
  # them checked (`{"stack", %{order: ["a", "b"]}}`, every name a string); a layout only a
  # registry knows holds its name, a string, and its options as given.
  defp layout(given) do
    case Layout.split(given) do
      {:error, faults} ->
        {:grid, nil, faults}

      {:ok, {"grid", options}} when options == %{} ->
        {:grid, Layout.builtin("grid"), []}

      {:ok, {name, options}} ->
        case Layout.builtin(name) do
          nil ->
            {if(options == %{}, do: name, else: {name, options}), nil, []}

          module ->
            case module.options(options) do
              {:ok, checked} -> {{name, checked}, module, []}
              # Its places are judged all the same: place/1 needs no options.
              {:error, faults} -> {{name, options}, module, faults}
            end
        end
    end
  end

  # Cells given as a list (spec/06 §3.2): each named by its `name`, or by a name derived
  # from its component and its source, and the list's order kept. A map is as it is.
  defp listed(cells) when is_list(cells) and cells != [] do
    attrs = cells |> Enum.with_index() |> Enum.map(&cell_attrs/1)
    explicit = for {%{name: name}, _i} <- attrs, name != nil, do: Names.name(name)

    # The names taken so far, one set: the explicit ones, then each named before it in list
    # order; and by each derived base, the number its search for a free name starts at,
    # since a name once taken stays taken. The order and the faults are gathered newest
    # first and reversed once, so the pass is linear.
    start = {MapSet.new(explicit), %{}, %{}, [], []}

    {_taken, _next, named, order, faults} =
      attrs
      |> Enum.reduce(start, fn {a, i}, {taken, next, named, order, faults} ->
        case cell_name(a, taken, next) do
          {:ok, name, next} when is_map_key(named, name) ->
            {taken, next, named, order, [{[:cells, i, :name], {:duplicate, name}} | faults]}

          {:ok, name, next} ->
            {MapSet.put(taken, name), next, Map.put(named, name, Map.delete(a, :name)),
             [name | order], faults}

          {:error, reason} ->
            fault = {[:cells, i | reason_path(reason)], reason_of(reason)}
            {taken, next, named, order, [fault | faults]}
        end
      end)

    {named, Enum.reverse(order), Enum.reverse(faults)}
  end

  defp listed([]), do: {%{}, nil, []}
  defp listed(cells), do: {cells, nil, []}

  defp cell_attrs({attrs, i}) when is_list(attrs) do
    if Keyword.keyword?(attrs), do: {Map.new(attrs), i}, else: {attrs, i}
  end

  defp cell_attrs({attrs, i}), do: {attrs, i}

  # A listed cell's name: its own, a name; else one derived; else why it has none.
  defp cell_name(%{} = attrs, taken, next) when not is_struct(attrs) do
    case Map.get(attrs, :name) do
      nil ->
        case derive(attrs, taken, next) do
          nil when is_map_key(attrs, :component) -> {:error, {[:name], :required}}
          nil -> {:error, {[:component], :required}}
          {name, next} -> {:ok, name, next}
        end

      given ->
        spelled = Names.name(given)

        if is_binary(spelled) and Regex.match?(@name, spelled),
          do: {:ok, spelled, next},
          else: {:error, {[:name], {:type, :name}}}
    end
  end

  defp cell_name(_other, _taken, _next), do: {:error, {[], {:type, :map}}}

  defp reason_path({path, _reason}), do: path
  defp reason_of({_path, reason}), do: reason

  # `<component's last word>_<source>` (`table_services`), the last word alone with no
  # source, numbered `_2`, `_3`, … past every name taken: the explicit names, then the
  # names derived before it in list order. A source that is no name adds nothing: its own
  # fault is the cell's. `next` holds, by base, the number the search starts at: every
  # number below it was taken when last searched, and still is. The name derived and
  # `next` moved past it, or nil.
  defp derive(attrs, taken, next) do
    word = attrs |> Map.get(:component) |> Names.name() |> last_word()

    base =
      case source_of(attrs) do
        source when is_binary(word) and is_binary(source) -> "#{word}_#{source}"
        _none -> word
      end

    if is_binary(base) and Regex.match?(@name, base) do
      n = free(base, Map.get(next, base, 1), taken)
      {numbered(base, n), Map.put(next, base, n + 1)}
    end
  end

  # The first number from `n` whose name isn't taken: 1 is the base itself, then `_2`, ….
  defp free(base, n, taken) do
    if MapSet.member?(taken, numbered(base, n)), do: free(base, n + 1, taken), else: n
  end

  defp numbered(base, 1), do: base
  defp numbered(base, n), do: "#{base}_#{n}"

  defp last_word(component) when is_binary(component),
    do: component |> String.split(".") |> List.last()

  defp last_word(_other), do: nil

  # The source a cell reads: its shorthand's, or its one slot's.
  defp source_of(%{source: source}), do: Names.name(source)

  defp source_of(attrs) do
    case Map.get(attrs, :slots) do
      %{} = slots when map_size(slots) == 1 ->
        [binding] = Map.values(slots)
        if is_map(binding), do: binding |> Map.get(:source) |> Names.name(), else: nil

      _other ->
        nil
    end
  end

  # The layout a surface takes when it names none (spec/06 §3.3): listed cells with no
  # place are stacked in the list's order, and a stack or a flow named with no order takes
  # the list's. A list of placed cells is a grid, as a map's is; one that places some cells
  # and not others is `:place_mixed`, never a guess, and its places are not judged.
  defp placement(nil, _cells, nil), do: {:grid, []}

  defp placement(nil, cells, order) do
    case cells |> Map.values() |> Enum.map(&placed?/1) |> Enum.uniq() do
      [false] -> {{:stack, order: order}, []}
      [true] -> {:grid, []}
      _mixed -> {:grid, [{[:cells], :place_mixed}]}
    end
  end

  defp placement(given, _cells, nil), do: {given, []}

  defp placement(given, _cells, order) do
    case Layout.split(given) do
      {:ok, {name, options}} when name in ["stack", "flow"] and not is_map_key(options, :order) ->
        {{name, Map.put(options, :order, order)}, []}

      _other ->
        {given, []}
    end
  end

  defp placed?(%{place: place}) when place != nil, do: true
  defp placed?(_attrs), do: false

  defp cells(nil, _layout), do: {%{}, [{[:cells], :required}]}

  defp cells(%{} = cells, _layout) when not is_struct(cells) and map_size(cells) == 0,
    do: {%{}, [{[:cells], :empty}]}

  defp cells(%{} = cells, layout) when not is_struct(cells) do
    {built, faults} =
      Enum.reduce(cells, {%{}, []}, fn {name, attrs}, {acc, faults} ->
        spelled = Names.name(name)

        cond do
          not (is_binary(spelled) and Regex.match?(@name, spelled)) ->
            {acc, [{[:cells, name], {:type, :name}} | faults]}

          true ->
            case Cell.new(attrs, layout) do
              # Whether a cell needs a place is its layout's: the grid's does.
              {:ok, %Cell{place: nil} = cell} when layout != nil ->
                absent =
                  case layout.place(nil) do
                    {:ok, _none} -> []
                    {:error, more} -> for {p, r} <- more, do: {[:cells, spelled, :place | p], r}
                  end

                {Map.put(acc, spelled, cell), prepend(absent, faults)}

              {:ok, cell} ->
                {Map.put(acc, spelled, cell), faults}

              {:error, more} ->
                {acc,
                 prepend(
                   for({path, reason} <- more, do: {[:cells, spelled | path], reason}),
                   faults
                 )}
            end
        end
      end)

    {built, Enum.reverse(faults)}
  end

  defp cells(_other, _layout), do: {%{}, [{[:cells], {:type, :map}}]}

  # -- validation --------------------------------------------------------------------------

  @doc """
  The static pass over a surface (spec/06 §3.4), with the host's registry and its sources
  by name, each `{source, context}`: `{:ok, %Macaw.Surface.Validated{}}` or every fault at
  once, by path from the surface. No I/O but each source's `describe`, and no viewer. An
  entry of any other shape is `{:bad_source, name}` at its binding's source.
  """
  @spec validate(t(), Macaw.Registry.t(), %{String.t() => {Macaw.Data.Source.t(), term()}}) ::
          {:ok, Macaw.Surface.Validated.t()} | {:error, [Fault.t(), ...]}
  def validate(%__MODULE__{} = surface, %Macaw.Registry{} = registry, sources),
    do: validate(surface, registry, sources, [])

  @doc """
  `validate/3` of a surface placed where `placement` says (spec/06 §2.6), the options
  `Macaw.Template.placement/2` answers for a region: `kind:`, the kind a cell naming none
  takes (`:content` by default), and `kinds:`, the kinds the place allows (every kind by
  default). A cell's kind the place doesn't allow is `{:kind_not_allowed, kind, kinds}` at
  `[:cells, name, :kind]`, beside the component's `{:kind_not_offered, kind, kinds}`. A
  `kind:` that isn't a kind is `{[:placement, :kind], {:enum, kinds}}`, `kinds:` that
  isn't a non-empty list of kinds `{[:placement, :kinds], {:type, :kinds}}`, another
  option `{[:placement, key], :unknown_key}`.
  """
  @spec validate(
          t(),
          Macaw.Registry.t(),
          %{String.t() => {Macaw.Data.Source.t(), term()}},
          keyword()
        ) :: {:ok, Macaw.Surface.Validated.t()} | {:error, [Fault.t(), ...]}
  def validate(%__MODULE__{} = surface, %Macaw.Registry{} = registry, sources, placement),
    do: Macaw.Surface.Validated.validate(surface, registry, sources, placement)

  @doc """
  The surface with its cells' default actions written out (spec/03 §1.3): each per-cell
  state declared under its name, `<cell>.<param>`, each parameter bound to it, and each
  cell's actions listed in full, its own and then the defaults', so nothing is hidden and
  an author can see or copy the wiring.

  It validates to the same cells and state as the surface given, and expanding again
  changes nothing. A cell whose component the registry lacks, or whose declarations or
  defaults fail, is left as written, for `validate/3` to report.

      iex> registry = Macaw.Registry.new!([Macaw.Builtin])
      iex> short = Macaw.Surface.build!("status", cells: [{"macaw.table", source: "services"}])
      iex> expanded = Macaw.Surface.expand(short, registry)
      iex> expanded.cells["table_services"].settings
      %{"first" => {:state, "table_services.first"}, "order" => {:state, "table_services.order"}, "sort" => {:state, "table_services.sort"}}
      iex> Map.keys(expanded.state)
      ["table_services.first", "table_services.order", "table_services.sort"]
      iex> Macaw.Surface.expand(expanded, registry) == expanded
      true
  """
  @spec expand(t(), Macaw.Registry.t()) :: t()
  def expand(%__MODULE__{} = surface, %Macaw.Registry{} = registry) do
    Enum.reduce(surface.cells, surface, fn {name, cell}, acc ->
      literal = for {k, v} <- cell.settings, not match?({:state, _}, v), into: %{}, do: {k, v}

      with {:ok, module} <- Macaw.Registry.component(registry, cell.component),
           {:ok, declarations} <- Macaw.Component.declarations(module, literal),
           {:ok, %{bound: bound} = defaults} when bound != %{} <-
             Macaw.Surface.Defaults.resolve(name, cell, module, declarations, acc.state) do
        settings = Map.merge(cell.settings, Map.new(bound, fn {p, s} -> {p, {:state, s}} end))
        cell = %{cell | settings: settings, actions: (cell.actions || []) ++ defaults.actions}

        %{
          acc
          | cells: Map.put(acc.cells, name, cell),
            state: Map.merge(acc.state, defaults.state)
        }
      else
        _left_as_written -> acc
      end
    end)
  end

  # -- fetching and rendering ---------------------------------------------------------------

  @typedoc "A slot's reader (`readers/2`): what fetching asks for it, or why it asks nothing."
  @type reader ::
          {:source, String.t(), Macaw.Data.Source.Request.t()}
          | {:derived, String.t(), Macaw.Data.Source.Request.t()}
          | {:state, String.t()}
          | {:invalid, [Fault.t(), ...]}

  @typedoc "One slot's reader in `readers/2`'s answer, with its cell and slot."
  @type reader_entry :: %{
          cell: String.t(),
          slot: String.t(),
          reader: reader(),
          clamped: boolean()
        }

  @typedoc "One cell as `cells/3` gives it: what its component renders, and where."
  @type cell_spec :: %{
          name: String.t(),
          module: module(),
          kind: atom(),
          classes: String.t(),
          instance: String.t(),
          assigns: map()
        }

  @typedoc "The surface's markup around its cells, as `chrome/2` gives it."
  @type chrome :: %{open: Phoenix.HTML.safe(), close: Phoenix.HTML.safe()}

  @typedoc "A reader's status, as `drawn/2` reads it."
  @type reader_status :: :live | :loading | :stale | {:down, term()} | {:invalid, [Fault.t()]}

  @doc """
  Each cell's deliveries and drawn state (spec/06 §3.5): `%{cell => %{deliveries:, drawn:}}`.
  `env`: `sources:` (as given to `validate/3`), `now:` and `ceiling:` (required),
  `viewer:` (`nil`), `width:` (`1200`), `row_height:` (`64`), `timeout:` (`5_000` ms), and
  `state:`, a `%Macaw.State{}` of this surface (without it, every state source at its
  initial value), and `mode:`, `theme:`, `heading_level:` and `links:` as `render/3` reads
  them: each slot's budget is asked in the context its cell renders in, its size the
  cell's declared size. Bound values are resolved first (spec/03 §1.4): each request param bound
  to a state takes its value, a slot bound to a state is delivered from it, and a slot
  whose source has a window field of the window's kind carries the `window` (a time
  window over a `:time` field, a numeric range over a `:number` one, both as the request's
  `window`, a box over a `:point` one as its `box`), all before pooling.
  Each fetch runs bounded in a process of its own, so it never blocks or crashes the caller.
  With `manager:`, a host's `Macaw.Surface.Reader` as `{module, arg}` (#443), each pooled
  request is read through its `window/3` once, in the caller, instead of fetched from the
  source, and what it answers is packed, finished and reduced as a fetch's is; its
  `:loading` draws the cells `loading` and its error `down`. A source gone or malformed since validation draws its cell `invalid`, and so does a value
  of `env` that can't fetch: a `ceiling:` that isn't a positive integer, a `now:` that isn't
  a `DateTime`, a `width:` or `row_height:` that isn't a positive number, a `timeout:` that
  isn't a non-negative integer, a `mode:`, `theme:`, `heading_level:` or `links:` a cell's
  context refuses, a `manager:` that isn't `nil` or a reader (`{[:manager], {:type,
  :reader}}`), any key given twice, a `state:` that isn't one of this surface, or no `state:`
  for a surface whose initial values need the host's. A bound param the source refuses
  draws its cell `invalid`. Leaving out `now:` or `ceiling:` is a wrong call, and raises.
  """
  @spec fetch(Macaw.Surface.Validated.t(), keyword()) :: %{String.t() => map()}
  defdelegate fetch(validated, env), to: Macaw.Surface.Fetch

  @doc """
  Each slot's reader as `fetch/2` builds it (spec/06 §3.5), pure: `{:ok, readers}` in
  reading order (each cell in the surface's order, its slots by name), or `{:error,
  faults}` for an `env` `fetch/2` refuses. `env` is `fetch/2`'s; `timeout:` is judged and
  otherwise unread. Each reader is `%{cell:, slot:, reader:, clamped:}`, its `reader` one of:

    * `{:source, name, request}`: the host source `name`, asked `request`, a
      `Macaw.Data.Source.Request` with its params (bound values resolved), window, box
      and `as_of`, order (resolved through the slot's binding), budget (in the cell's
      context, at its declared size, clamped to the ceiling), viewer and now;
    * `{:derived, name, request}`: the same, of a source whose entry is a derived source's
      output (`Macaw.Data.Derived.Output`);
    * `{:state, name}`: a slot bound to the state source `name`, delivered from the state
      and never fetched;
    * `{:invalid, faults}`: a reader `fetch/2` draws `invalid`, by path from the surface:
      a bad budget, an order of no shape or naming a field the schema lacks, a bound param
      the source refuses, a source gone or malformed, or a request they can't make.

  `clamped` is whether the ceiling cut the budget, so the delivery says `reduced_by:
  :runtime`. `fetch/2` pools the source readers whose requests are equal but for their
  budgets, at the largest. The faults of an `env` are by key: `{[:ceiling], :required}`,
  `{[:now], :required}`, `fetch/2`'s bad values (a context's at `[:mode]`, `[:theme]`,
  `[:heading_level]` and `[:links]` among them), and the state's
  (`{[:state], {:type, :state}}`, `{:surface_mismatch, name}`, or `Macaw.State.new/2`'s);
  an `env` that isn't a keyword list is `{[], {:type, :keyword}}`.
  """
  @spec readers(Macaw.Surface.Validated.t(), keyword()) ::
          {:ok, [reader_entry()]} | {:error, [Fault.t(), ...]}
  defdelegate readers(validated, env), to: Macaw.Surface.Readers

  @doc """
  A slot's drawn state from its reader's status and its delivery (spec/06 §3.5), the rule
  `fetch/2` draws by: `{:ok, state}`, or `{:error, faults}` for a status or delivery it
  doesn't know. `delivery` is the slot's delivery, the last one kept, or `nil`; `status`:

    * `:live`, answered: the delivery's facts in the one precedence, `no_data` for an
      empty one (or none) whatever else it says, `stale` for `served.stale` (also when
      capped), `capped` for `capped` or `reduced_by` anything, else `live`;
    * `:stale`, unanswered past its time: `stale`, unless the delivery is empty;
    * `:loading` is `loading`; `{:down, reason}` is `down`, but a derived source down with
      a last good output (`{:down, {:derived, id, kind}}` and a delivery) is `stale`;
    * `{:invalid, faults}` is `invalid`.

  A cell's state is its slots' highest, `Macaw.Component.Drawn.pick/1`.
  """
  @spec drawn(reader_status(), Macaw.Data.Delivery.t() | nil) ::
          {:ok, Macaw.Component.Drawn.t()} | {:error, [Fault.t(), ...]}
  defdelegate drawn(status, delivery), to: Macaw.Surface.Readers

  @doc """
  The surface's markup (spec/06 §3.6), a safe value: its title at `heading_level:` (`2`),
  then its cells in reading order, in `mode:` (`:socketless`), with `theme:`, `now:`,
  `width:`, `row_height:` and `state:` as for fetching. Each setting bound to a state
  renders at its value, through a `:contained` component's `bound/3`. With `links:`, the
  host's `[params: params, to: fun]` (spec/03 §3.3), a `:socketless` render gives each cell
  a link builder: an event's `href` is `to` of the params with the state the event would
  give written in, so the table's sort headers are links to the sorted view. With `legal:`,
  the current legal values by name as `Macaw.State.apply/3` takes them, the view controls
  (spec/05 §6.7) offer them; a control a `values_from` state's values aren't given for draws
  `loading`. It has no fault to
  answer, so a value it can't build a cell's context from, or a state it can't render at,
  is a wrong call, and raises (spec/00 §4.3).
  """
  @spec render(Macaw.Surface.Validated.t(), map(), keyword()) :: Phoenix.HTML.safe()
  defdelegate render(validated, fetched, env), to: Macaw.Surface.Render

  @doc """
  Each cell as `render/3` renders it (spec/06 §3.6), in reading order: `{:ok, cells}`, or
  `{:error, faults}` for an `env` or `fetched` it can't render, never a raise. `fetched` is
  `fetch/2`'s answer and `env` is `render/3`'s, with `values:`, a map of cell name to a
  `:contained` cell's value: given, it is the cell's value as it is, and otherwise its
  value is built by its transitions (`init/2`, each delivery in slot order, each bound
  setting through `bound/3` in name order, then `size/2`). Each cell is `%{name:, module:,
  kind:, classes:, instance:, assigns:}`: its component renders `module.render(kind,
  assigns)` with the seven assigns (its context, settings, declarations, drawn state,
  deliveries or value, and what its component prepared for the placement) inside `<div
  class="classes" id="instance">`.

  Its faults: `{[:now], :required}`, a value a cell's context refuses by its key (`[:now]`,
  `[:width]`, `[:row_height]`, `[:mode]`, `[:theme]`, `[:heading_level]`, `[:links]`),
  `{[:values], {:type, :map}}`, `{[key], :duplicate}` for a key given twice, a state it
  can't render at (`{[:state], …}` or
  `Macaw.State.new/2`'s), and a cell `fetched` lacks or holds in no shape, at `[:fetched,
  name]`; an `env` that isn't a keyword list is `{[], {:type, :keyword}}`.
  """
  @spec cells(Macaw.Surface.Validated.t(), map(), keyword()) ::
          {:ok, [cell_spec()]} | {:error, [Fault.t(), ...]}
  defdelegate cells(validated, fetched, env), to: Macaw.Surface.Cells

  @doc """
  One cell as `cells/3` builds it (spec/06 §3.6): `{:ok, cell}`, the entry of `cells/3`
  named `name`, at the cost of that cell alone, whatever the surface's other cells, so a
  runtime re-renders one cell without building the rest. `fetched` and `env` are as for
  `cells/3`, and only `name`'s entry of `fetched` is read. It is `cells/4` of one name.

  Its faults are `cells/3`'s, and a name no cell of the surface has,
  `{[:name], {:unknown_cell, name}}`, never a raise.
  """
  @spec cell(Macaw.Surface.Validated.t(), String.t(), map(), keyword()) ::
          {:ok, cell_spec()} | {:error, [Fault.t(), ...]}
  defdelegate cell(validated, name, fetched, env), to: Macaw.Surface.Cells

  @doc """
  Each contained cell's value as `cells/3` builds it (spec/06 §3.6): `{:ok, %{name =>
  value}}`, its faults `cells/3`'s. Built from a fetch, it is what every render of that
  fetch at that state gives the cell, so a host builds it once and passes it as `values:`,
  and no render runs a cell's transitions (init, each delivery, each bound setting, the
  selection, the size) again. The host holds it, as it holds `fetched`: macaw keeps no
  cache. A new fetch, a changed state or another env is a new `values/3`.
  """
  @spec values(Macaw.Surface.Validated.t(), map(), keyword()) ::
          {:ok, %{String.t() => term()}} | {:error, [Fault.t(), ...]}
  defdelegate values(validated, fetched, env), to: Macaw.Surface.Cells

  @doc """
  The cells named, as `cells/3` builds them (spec/06 §3.6): `{:ok, cells}`, `cells/3`'s
  entry of each name, in the order named. What every cell is built from (the env judged,
  the state resolved, the link builder, the cells' heading level) is built once for all of
  them, so a runtime re-rendering the k cells an event affects pays for it once, not k
  times. `fetched` and `env` are as for `cells/3`, and only the named cells' entries of
  `fetched` are read. `cells/3` is it over the reading order, and `cell/4` over one name.

  Its faults are `cells/3`'s, then `{[:names], {:unknown_cell, name}}` for each name no
  cell of the surface has, and `{[:names], {:type, :list}}` for names that aren't a list,
  never a raise.
  """
  @spec cells(Macaw.Surface.Validated.t(), [String.t()], map(), keyword()) ::
          {:ok, [cell_spec()]} | {:error, [Fault.t(), ...]}
  defdelegate cells(validated, names, fetched, env), to: Macaw.Surface.Cells

  @doc """
  The surface's markup around its cells (spec/06 §3.6): `{:ok, %{open:, close:}}`, two
  safe values, the surface's `div`, its title at `heading_level:` (`2`) and its layout's
  container, then their closing tags. `render/3` is `open`, each of `cells/3`'s cells in
  its `div`, then `close`. A `heading_level:` that isn't one is its fault, and so is a key
  given twice, `{[key], :duplicate}`; an `env` that
  isn't a keyword list is `{[], {:type, :keyword}}`.
  """
  @spec chrome(Macaw.Surface.Validated.t(), keyword()) ::
          {:ok, chrome()} | {:error, [Fault.t(), ...]}
  defdelegate chrome(validated, env), to: Macaw.Surface.Cells

  @doc """
  Fetches and renders in one call: `render(validated, fetch(validated, env), env)`, the env
  judged once for both, and, when it gives no `legal:`, the view controls' legal values read
  with its sources (spec/05 §6.7). Its keys are checked once for one given twice, its state
  resolved and the viewer's preferences built once (spec/06 §3.6).
  """
  @spec render(Macaw.Surface.Validated.t(), keyword()) :: Phoenix.HTML.safe()
  def render(%Macaw.Surface.Validated{} = validated, env) when is_list(env),
    do: Macaw.Surface.Render.fetch_render(validated, env)

  @doc """
  A surface validated, fetched and rendered in one call (spec/06 §3.7): `{:ok, html}`, a
  safe value, or `{:error, faults}`, validation's own. `surface` is a `%Macaw.Surface{}`,
  `{:ok, surface}` or `{:error, faults}` (a pipe from `new/1` or `build/2`), or the attrs
  `new/1` takes, whose faults are answered as they are.

  `env` is as `fetch/2` and `render/3` take it, with defaults a host would otherwise
  restate on every call:
  - `sources:`, given once, required;
  - `registry:`, the built-in registry (`Macaw.Registry.from_config([])`, a constant built
    when macaw is compiled, never per call) unless given, so
    a surface naming another package's component needs the host's registry;
  - `now:`, one clock read here, in this host-side call, unless given (never in a source
    or a component);
  - `ceiling:`, required: the most rows a slot may receive is the host's to choose, and a
    limit is never silently off;
  - `mode:`, `:socketless` unless given, or, given a LiveView `socket:`, `:live` once it is
    connected and `:socketless` before, as `Phoenix.LiveView.connected?/1` reads it;
  - `state:`, the surface's `%Macaw.State{}`, or every state source at its initial value
    when not given;
  - `links:`, `nil` unless given, or the host's links for a render with no socket;
  - `legal:`, the legal values the view controls offer (spec/05 §6.7), read here with
    `legal/3` of the controls' `values_from` states unless given.

  It validates the surface on every call, so it is the convenience for a one-off. A hot
  path validates once, when the document is loaded or changes, keeps the validated surface,
  and calls `render/2` per request, or `fetch/2` once and `render/3` for each render of
  that fetch with `values/3`'s answer as `values:`.

  A surface that isn't one answers its own faults. An env that can't show it answers every
  fault of the env, by its key: `{[:sources], :required}` (or `{:type, :map}`),
  `{[:registry], {:type, :registry}}`, `{[:ceiling], :required}`, and a value given that
  can't be used: `{[:ceiling], {:type, :pos_integer}}`, `{[:now], {:type, :time}}`, `{[:width],
  {:type, :pos_number}}`, the same at `[:row_height]`, `{[:timeout], {:type,
  :non_neg_integer}}`, `{[:manager], {:type, :reader}}`, and a context's faults at `[:mode]`, `[:theme]` and
  `[:heading_level]`, a `links:` it can't use by key (`{[:links], {:type, :keyword}}`,
  `{[:links, key], :unknown_key}`, `{[:links, :params], {:type, :map}}`, `{[:links, :to],
  :required}`, `{[:links, :to], :not_a_function}`, and a `hidden:` that isn't a map of
  text, `{[:links, :hidden], {:type, :map}}` or `{[:links, :hidden, name], {:type, :text}}`), a `legal:` `Macaw.State.apply/3`
  refuses (`{[:legal], {:type, :map}}`), `{[:state], {:type, :state}}`, and
  `{[key], :duplicate}` for any key given twice. An env that isn't a keyword list
  is `{[], {:type, :keyword}}`. Then validation's faults; then a
  state of another surface, `{[:state], {:surface_mismatch, name}}`, or, with no state,
  `Macaw.State.new/2`'s faults.
  """
  @spec show(t() | {:ok, t()} | keyword() | map(), keyword()) ::
          {:ok, Phoenix.HTML.safe()} | {:error, [Fault.t(), ...]}
  def show({:ok, %__MODULE__{} = surface}, env), do: show(surface, env)
  def show({:error, faults}, _env) when is_list(faults), do: {:error, faults}

  def show(%__MODULE__{} = surface, env) when is_list(env) do
    with {:ok, env} <- shown(env),
         {:ok, validated} <- validate(surface, env[:registry], env[:sources]),
         {:ok, state} <- Macaw.State.resolve(validated, env[:state]),
         do: {:ok, render(validated, Keyword.put(env, :state, state))}
  end

  def show(attrs, env) do
    with {:ok, surface} <- new(attrs), do: show(surface, env)
  end

  # The env with the host's defaults filled in (the registry, now, the ceiling and the
  # mode), or every fault of it by key.
  defp shown(env) do
    if Keyword.keyword?(env), do: shown_keyword(env), else: {:error, [{[], {:type, :keyword}}]}
  end

  defp shown_keyword(env) do
    {registry, r} = shown_registry(Keyword.fetch(env, :registry))

    s =
      case Keyword.fetch(env, :sources) do
        {:ok, %{} = sources} when not is_struct(sources) -> []
        {:ok, _other} -> [{[:sources], {:type, :map}}]
        :error -> [{[:sources], :required}]
      end

    c = if Keyword.has_key?(env, :ceiling), do: [], else: [{[:ceiling], :required}]

    values =
      Macaw.Surface.Env.duplicate_faults(env) ++
        Macaw.Surface.Env.fetch_faults(env) ++ Macaw.Surface.Env.render_faults(env)

    t =
      case Keyword.get(env, :state) do
        nil -> []
        %Macaw.State{} -> []
        _other -> [{[:state], {:type, :state}}]
      end

    case Fault.sort(s ++ r ++ c ++ values ++ t) do
      [] ->
        {:ok,
         env
         |> Keyword.put(:registry, registry)
         |> Keyword.put_new_lazy(:now, &DateTime.utc_now/0)
         |> Keyword.put_new_lazy(:mode, fn -> mode(Keyword.get(env, :socket)) end)}

      faults ->
        {:error, faults}
    end
  end

  # The registry given, else the built-in one, a constant built when macaw is compiled.
  defp shown_registry({:ok, %Macaw.Registry{} = registry}), do: {registry, []}
  defp shown_registry({:ok, _other}), do: {nil, [{[:registry], {:type, :registry}}]}
  defp shown_registry(:error), do: {Macaw.Registry.Builtin.registry(), []}

  # A LiveView socket is connected once it has a transport process (connected?/1's rule).
  defp mode(nil), do: :socketless
  defp mode(%{transport_pid: pid}) when is_pid(pid), do: :live
  defp mode(%{transport_pid: nil}), do: :socketless

  @doc """
  The theme a render of `env` applies (spec/06 §3.6, spec/03 §1.7.3): `{:ok, %{theme:,
  class:, stylesheet:, faults:}}`. With the viewer's `theme` preference set to a name the
  registry the surface was validated against holds (`Macaw.Registry.theme/2`), `theme` is
  that theme, the one every cell's context carries whatever `theme:` the env gives, and
  `class` its class, `"mw-theme-<name>"`, which the surface's `div` carries beside
  `mw-surface`. Unset, `theme` is the env's `theme:`, else `Macaw.Layers.Theme.default/0`,
  and `class` is `nil`: the render is what it always was. `stylesheet` is `{path, css}`, the
  theme's rule (`Macaw.Layers.Theme.Sheet.rule/1`) at its content address, which the
  host serves from `'self'` and the page links.

  A preference naming no theme the registry holds is a fault, and the render falls back as
  if it were unset: `faults` is `[{[:state, "theme"], {:unknown_theme, name}}]`, `[]`
  otherwise. The state is `env`'s `state:` as the cells read it, so a live render of a new
  state applies its theme, and so does one restored from a URL with no socket.

  Its own faults, never a raise: a `theme:` a cell's context refuses, at `[:theme]`, any key
  given twice, `{[key], :duplicate}`, a state it can't render at, as `cells/3`'s, a theme's
  name its stylesheet can't hold, `{[:theme, :name], {:type, :word}}`, and `{[], {:type,
  :keyword}}` for an `env` that isn't a keyword list.
  """
  @spec theme(Macaw.Surface.Validated.t(), keyword()) ::
          {:ok,
           %{
             theme: Macaw.Layers.Theme.t(),
             class: String.t() | nil,
             stylesheet: {String.t(), String.t()},
             faults: [Fault.t()]
           }}
          | {:error, [Fault.t(), ...]}
  defdelegate theme(validated, env), to: Macaw.Surface.Theme, as: :applied

  @doc """
  The stylesheet a validated surface's layout places its cells by, and its path, its content
  address: `{path, css}`, for the host to serve from `'self'` (spec/06 §3.3). The grid's,
  the stack's and the flow's are each one sheet; an areas layout's is its template's.
  """
  @spec stylesheet(Macaw.Surface.Validated.t()) :: {String.t(), String.t()}
  def stylesheet(%Macaw.Surface.Validated{layout: {layout, options}}) do
    css = layout.stylesheet(options)
    {Macaw.Component.Stylesheet.path(css), css}
  end

  @doc """
  Which layer set each of a cell's settings (spec/07 §1): `{:ok, entries}`, or `:error` for
  a name that is no cell of the surface. A configured component is one stack, its
  component's defaults, then its preset when it names one, then its own settings, and each
  entry is `%{path: [param], value, layer, overrode}`, in name order: `layer` is
  `:defaults`, `{:preset, name}` or `:cell`, and `overrode` the layers below it that held
  the setting, lowest first (`Macaw.Preset.explain/1`). So "why is this table sorted by
  date?" is answered like any other value. The layers are built here, when asked, never
  when the surface is validated, so a host that never explains pays nothing for them.

      iex> surface = Macaw.Surface.build!("status", cells: [{"macaw.table", name: "services", source: "services", settings: %{"order" => "desc"}}])
      iex> sources = %{"services" => {%Macaw.Test.Rows{}, nil}}
      iex> {:ok, validated} = Macaw.Surface.validate(surface, Macaw.Registry.new!([Macaw.Builtin]), sources)
      iex> {:ok, entries} = Macaw.Surface.explain_settings(validated, "services")
      iex> Enum.find(entries, &(&1.path == ["order"]))
      %{path: ["order"], value: "desc", layer: :cell, overrode: [:defaults]}
  """
  @spec explain_settings(Macaw.Surface.Validated.t(), String.t()) :: {:ok, [map()]} | :error
  def explain_settings(%Macaw.Surface.Validated{cells: cells}, cell) do
    case Map.fetch(cells, cell) do
      {:ok, built} -> {:ok, Macaw.Preset.explain(Macaw.Surface.Validated.layers(built))}
      :error -> :error
    end
  end

  @doc """
  The current legal values of every state source declaring `values_from` (spec/07 §2.2):
  `{:ok, legal}`, each such state's values by name, a `MapSet` of them, a category's by
  spelling, for `Macaw.State.apply/3`'s `legal:`, or every fault at once. Each value is
  spelled once here, so checking an event's write is a membership test of each value it
  writes, whatever the number of legal ones. This is the request-time check's I/O: each `"source.field"` is
  read once through the host's source, with the request's viewer: the field's declared
  values when its schema has them, else the distinct values of a fetch of it, bounded as a
  slot's fetch is, or, with `manager:`, its distinct values read through the host's
  `Macaw.Surface.Reader` (`distinct/4`, #443). It is `legal/3` with every name; a host
  checking one event reads only the states it writes with `legal/3`'s `names:`.

  `env`: `sources:`, the host's sources by name, and `now:`, required; `viewer:`, `nil`
  for the anonymous viewer; `timeout:`, 5 seconds; `manager:`, `nil` or a reader as
  `{module, arg}`. A bad env is its faults by key (`{[:sources], {:type, :map}}`,
  `{[:now], :required}`, `{[:manager], {:type, :reader}}`, `{[key], :unknown_key}` and the
  like). A state whose values can't be read is a fault at `[:state, name, :values_from]`:
  `{:unknown_source, name}`, `{:bad_source, name}`, `{:unknown_field, field}`, or
  `{:unavailable, why}` for a source that can't answer now.

      iex> rows = [%{"t" => ~U[2026-11-18 12:00:00Z], "v" => 1, "host" => "a"}, %{"t" => ~U[2026-11-18 12:01:00Z], "v" => 2, "host" => "b"}]
      iex> sources = %{"services" => {%Macaw.Test.Rows{rows: rows}, nil}}
      iex> surface = Macaw.Surface.build!("status", state: %{"host" => %{type: :category, values_from: "services.host"}}, cells: [{"macaw.table", source: "services"}])
      iex> {:ok, validated} = Macaw.Surface.validate(surface, Macaw.Registry.new!([Macaw.Builtin]), sources)
      iex> Macaw.Surface.legal(validated, sources: sources, now: ~U[2026-11-18 12:05:00Z])
      {:ok, %{"host" => MapSet.new(["a", "b"])}}
  """
  @spec legal(Macaw.Surface.Validated.t(), keyword()) ::
          {:ok, %{String.t() => MapSet.t()}} | {:error, [Fault.t(), ...]}
  def legal(%Macaw.Surface.Validated{} = validated, env), do: legal(validated, env, [])

  @doc """
  The current legal values of the named states only (spec/07 §2.2): `legal/2`'s answer
  for those names, read at the cost of their sources alone, so a host checking one event
  reads only the states its actions write (`Macaw.State.writes/2`), whatever the
  surface's other states. `legal/2` is it with every name.

  `options`: `names:`, the state names to read, every state's when not given. Each named
  state declaring `values_from` answers its `MapSet` as `legal/2` does, its source and
  field read once whatever the names that share them; a named state that doesn't declare
  `values_from` answers no entry, and no source is read for it, a standard state or a
  preference (spec/03 §1.2, §1.7.3) among them, since an action may write one. `env` is
  `legal/2`'s, and its faults come with the options' at once: a name no state of the
  surface has, `{[:names], {:unknown_state, name}}`; names that aren't a list,
  `{[:names], {:type, :list}}`; another key, `{[key], :unknown_key}`; a key given twice,
  `{[key], :duplicate}`; options that aren't a keyword list, `{[], {:type, :keyword}}`.

      iex> rows = [%{"t" => ~U[2026-11-18 12:00:00Z], "v" => 1, "host" => "a"}]
      iex> sources = %{"services" => {%Macaw.Test.Rows{rows: rows}, nil}}
      iex> state = %{"host" => %{type: :category, values_from: "services.host"}, "tier" => %{type: :category, values_from: "services.host"}, "open" => %{type: :number}}
      iex> surface = Macaw.Surface.build!("status", state: state, cells: [{"macaw.table", source: "services"}])
      iex> {:ok, validated} = Macaw.Surface.validate(surface, Macaw.Registry.new!([Macaw.Builtin]), sources)
      iex> env = [sources: sources, now: ~U[2026-11-18 12:05:00Z]]
      iex> Macaw.Surface.legal(validated, env, names: ["host", "open"])
      {:ok, %{"host" => MapSet.new(["a"])}}
      iex> Macaw.Surface.legal(validated, env, names: ["nope"])
      {:error, [{[:names], {:unknown_state, "nope"}}]}
  """
  @spec legal(Macaw.Surface.Validated.t(), keyword(), keyword()) ::
          {:ok, %{String.t() => MapSet.t()}} | {:error, [Fault.t(), ...]}
  defdelegate legal(validated, env, options), to: Macaw.Surface.Legal

  # -- the forms ---------------------------------------------------------------------------

  @doc """
  The surface as its node: its keys, each cell as its map, every name a string and every
  setting and param the term it is.
  """
  @spec node(t()) :: map()
  def node(%__MODULE__{} = surface) do
    %{name: surface.name, layout: surface.layout, cells: Map.new(surface.cells, &cell_node/1)}
    |> then(fn node -> if surface.title, do: Map.put(node, :title, surface.title), else: node end)
    |> then(fn node ->
      # Written only when not empty, so a surface with no state is the value it always was.
      if surface.state == %{},
        do: node,
        else:
          Map.put(node, :state, Map.new(surface.state, fn {n, s} -> {n, StateSource.node(s)} end))
    end)
    |> then(fn node ->
      # Written only when not empty, as `state` is (spec/03 §1.7.2).
      if surface.variables == %{}, do: node, else: Map.put(node, :variables, surface.variables)
    end)
    |> then(fn node ->
      # Written only when not empty, as `state` is.
      if surface.links == %{}, do: node, else: Map.put(node, :links, surface.links)
    end)
    |> then(fn node ->
      # Written only when not empty, as `state` is (spec/03 §5.1).
      if surface.exports == %{}, do: node, else: Map.put(node, :exports, surface.exports)
    end)
    |> then(fn node ->
      # Written only when not empty, as `state` is (#482).
      if surface.colors == %{}, do: node, else: Map.put(node, :colors, surface.colors)
    end)
  end

  defp cell_node({name, %Cell{} = cell}) do
    node = %{
      component: cell.component,
      settings: cell.settings,
      slots:
        Map.new(cell.slots, fn {slot, binding} ->
          {slot, %{source: binding.source, fields: binding.fields, params: binding.params}}
        end)
    }

    node = if cell.place, do: Map.put(node, :place, cell.place), else: node
    # Written only when given, so a cell with inline settings is the value it was (spec/07 §1).
    node = if cell.preset, do: Map.put(node, :preset, cell.preset), else: node
    # Written only when given: a kind left to its placement stays so (spec/06 §2.6).
    node = if cell.kind, do: Map.put(node, :kind, cell.kind), else: node
    node = if cell.actions == nil, do: node, else: Map.put(node, :actions, cell.actions)
    node = if cell.exports == %{}, do: node, else: Map.put(node, :exports, cell.exports)
    # Written only when given, so a cell that isn't a container is the value it was.
    node = if cell.panes == nil, do: node, else: Map.put(node, :panes, cell.panes)
    {name, if(cell.source, do: Map.merge(node, shorthand(cell.source)), else: node)}
  end

  # The source shorthand as written (spec/06 §3.2): `fields` and `params` only when given.
  defp shorthand(%{source: source, fields: fields, params: params}) do
    %{source: source}
    |> then(&if(fields == %{}, do: &1, else: Map.put(&1, :fields, fields)))
    |> then(&if(params == %{}, do: &1, else: Map.put(&1, :params, params)))
  end

  @doc "`%{surface: node}`: the surface as a fragment."
  @spec fragment(t()) :: %{surface: map()}
  def fragment(%__MODULE__{} = surface), do: %{surface: node(surface)}

  @doc "`%{version: current, surface: node}`: the surface's value as a document."
  @spec to_map(t()) :: %{version: pos_integer(), surface: map()}
  def to_map(%__MODULE__{} = surface), do: %{version: current(), surface: node(surface)}

  @doc """
  The JSON document, `{:ok, json}`, stamped `"$version"`, written by the JSON adapter
  (`Macaw.Layers.Form`): a name as its string, a color by its tags, a time as `$time`, a
  point as `$point`, an atom as `$atom`. A value JSON can't hold is refused at its path,
  `{:type, :term}`, and a map key in a setting or param that isn't a string
  `{:type, :name}`.
  """
  @spec to_json(t()) :: {:ok, String.t()} | {:error, [Fault.t(), ...]}
  def to_json(%__MODULE__{} = surface), do: Form.to_json(fragment(surface), __MODULE__)

  @doc """
  The surface a document value holds, judged as terms, or every fault by path from the
  document: the version first, so nothing of a newer document is judged, then the
  envelope, then every URL it holds against the host's policy, then `new/1` (its faults
  under `:surface`). No form is written or read, so no limit applies: the limits bound
  what reading an encoding costs (`from_json/2`).

  `urls:` the `Macaw.Layers.Url.Policy` the host reads with, as `from_json/2` takes it:
  without it, the empty policy, which allows no URL. A URL it refuses is
  `{path, {:url, reason}}`, never quoting the URL, at the path `from_json/2` gives, so the
  two readers answer one document alike (spec/06 §3.1). A `urls:` that isn't a policy is
  `{:type, :url_policy}` at `[:urls]`, judged before the document.
  """
  @spec from_map(term(), keyword()) :: {:ok, t()} | {:error, [Fault.t(), ...]}
  def from_map(document, opts \\ []) do
    with {:ok, policy} <- url_policy(opts), do: from_map_with(document, policy)
  end

  defp from_map_with(document, policy) when is_map(document) and not is_struct(document) do
    {version, value} = Map.pop(document, :version, current())

    with {:ok, _version} <- Version.check(%{Version.stamp() => version}, __MODULE__),
         {:ok, %{surface: node} = checked} <- Document.check(value, __MODULE__),
         [] <- Url.Policy.check(checked, policy) do
      surface(node)
    else
      [_ | _] = faults -> {:error, faults}
      {:error, faults} -> {:error, faults}
    end
  end

  defp from_map_with(_other, _policy), do: {:error, [{[], {:type, :map}}]}

  # The host's URL policy, as macaw_layers' reader takes it: closed when not given.
  defp url_policy(opts) do
    case Keyword.get(opts, :urls, %Url.Policy{}) do
      %Url.Policy{} = policy -> {:ok, policy}
      _other -> {:error, [{[:urls], {:type, :url_policy}}]}
    end
  end

  @doc """
  The surface a JSON document holds: read through the JSON adapter
  (`Macaw.Layers.Form.read/3`: every gate, the version, the limits and the migration, then
  the value, judged, then every URL against the host's policy), then `new/1`, every fault
  by path from the document as `from_map/2` gives them. `limits:` as
  `Macaw.Layers.Form.gates/3` takes them; `vocabulary:` the atoms a setting or param may
  spell beyond the document's own words, since no other atom is made from a document;
  `urls:` the host's `Macaw.Layers.Url.Policy`, closed when not given (`from_map/2`).
  """
  @spec from_json(String.t(), keyword()) :: {:ok, t()} | {:error, [Fault.t(), ...]}
  def from_json(json, opts \\ []) when is_binary(json) do
    with {:ok, %{surface: node}} <-
           Form.read(json, __MODULE__, Keyword.take(opts, [:limits, :vocabulary, :urls])),
         do: surface(node)
  end

  # A document's surface node, built: `new/1`'s faults are by path from the surface, so a
  # reader's are put under the document's `:surface`, where the node sits (spec/06 §3.1).
  defp surface(node) do
    case new(node) do
      {:ok, surface} -> {:ok, surface}
      {:error, faults} -> {:error, for({path, reason} <- faults, do: {[:surface | path], reason})}
    end
  end

  # -- the behaviors -----------------------------------------------------------------------

  @impl Version
  def current, do: 1

  # The line is at its first version, so no step exists yet.
  @impl Version
  def step(document, _from), do: {:ok, document}

  @doc false
  # The envelope's value: a surface node, and nothing else.
  @impl Document
  def validate(document) do
    unknown = Document.unknown_keys(document, [:surface])

    surface =
      case Map.fetch(document, :surface) do
        :error -> [{[:surface], :required}]
        {:ok, node} when is_map(node) -> []
        {:ok, _other} -> [{[:surface], {:type, :map}}]
      end

    case unknown ++ surface do
      [] -> :ok
      faults -> {:error, Fault.sort(faults)}
    end
  end

  @impl Form
  def tags, do: Macaw.Surface.Tags
  @impl Form
  def keys, do: Words.keys()
  @impl Form
  def atoms, do: Words.atoms()

  # The surface's names are strings in every name map; a setting's or param's value is data,
  # so its maps are name maps at every depth.
  @impl Form
  def name_map?([:surface, :cells]), do: true
  def name_map?([:surface, :state]), do: true
  def name_map?([:surface, :variables]), do: true
  def name_map?([:surface, :links]), do: true
  def name_map?([:surface, :exports]), do: true
  def name_map?([:surface, :colors]), do: true
  def name_map?([:surface, :colors, _field]), do: true
  def name_map?([:surface, :cells, _cell, :exports]), do: true
  def name_map?([:surface, :cells, _cell, :slots]), do: true
  def name_map?([:surface, :cells, _cell, :slots, _slot, :fields]), do: true
  def name_map?([:surface, :cells, _cell, :slots, _slot, :params | _]), do: true
  def name_map?([:surface, :cells, _cell, :settings | _]), do: true
  def name_map?([:surface, :cells, _cell, :fields]), do: true
  def name_map?([:surface, :cells, _cell, :params | _]), do: true
  def name_map?([:surface, :cells, _cell, :actions, _i, :params]), do: true
  def name_map?(_path), do: false

  # A point is `$point`, a layout with options `$layout` (its name and its options, a node
  # of the surface's keys), a color by the colors' own tags (`Macaw.Layers.Color.Form`).
  # A binding to state is `$state`, a host's initial value `$host`, an action's event path
  # `$event` (spec/03 §1.1, §1.3, §1.4).
  @impl Form
  def encode_value({:state, name}) when is_binary(name), do: {:ok, %{"$state" => name}}
  def encode_value({:host, key}) when is_binary(key), do: {:ok, %{"$host" => key}}
  def encode_value({:param, name}) when is_binary(name), do: {:ok, %{"$param" => name}}

  def encode_value({:export, surface, name}) when is_binary(surface) and is_binary(name),
    do: {:ok, %{"$export" => [surface, name]}}

  def encode_value({:event, word}) when is_atom(word),
    do: {:ok, %{"$event" => Atom.to_string(word)}}

  def encode_value({:event, [word, key]}) when is_atom(word) and is_binary(key),
    do: {:ok, %{"$event" => [Atom.to_string(word), key]}}

  def encode_value({lon, lat}) when is_number(lon) and is_number(lat),
    do: {:ok, %{"$point" => [lon, lat]}}

  def encode_value({name, options}) when is_binary(name) and is_map(options) do
    case Form.encode_term(options, __MODULE__, [{:tag, "$layout"}, 1]) do
      {:ok, form} -> {:ok, %{"$layout" => [name, form]}}
      {:error, _faults} -> :default
    end
  end

  def encode_value(term), do: ColorForm.encode_value(term)

  @impl Form
  def decode_value("$state", name) when is_binary(name), do: {:ok, {:state, name}}
  def decode_value("$state", _other), do: :default
  def decode_value("$host", key) when is_binary(key), do: {:ok, {:host, key}}
  def decode_value("$host", _other), do: :default
  def decode_value("$param", name) when is_binary(name), do: {:ok, {:param, name}}
  def decode_value("$param", _other), do: :default

  def decode_value("$export", [surface, name]) when is_binary(surface) and is_binary(name),
    do: {:ok, {:export, surface, name}}

  def decode_value("$export", _other), do: :default

  # An event path's first word reads back as the atom it was, and only one of the five
  # paths' (spec/03 §1.3); a key or field is the name it is.
  def decode_value("$event", "value"), do: {:ok, {:event, :value}}
  def decode_value("$event", "identity"), do: {:ok, {:event, :identity}}

  def decode_value("$event", [word, key]) when is_binary(key) do
    case word do
      "value" -> {:ok, {:event, [:value, key]}}
      "identity" -> {:ok, {:event, [:identity, key]}}
      "row" -> {:ok, {:event, [:row, key]}}
      _other -> :default
    end
  end

  def decode_value("$event", _other), do: :default

  def decode_value("$point", [lon, lat]) when is_number(lon) and is_number(lat),
    do: {:ok, {lon, lat}}

  def decode_value("$point", _other), do: :default

  def decode_value("$layout", [name, options]) when is_binary(name) and is_map(options),
    do: {:ok, {name, options}}

  def decode_value("$layout", _other), do: :default
  def decode_value(tag, payload), do: ColorForm.decode_value(tag, payload)

  @impl Macaw.Layers.Fragment
  def root, do: :surface_document

  @impl Macaw.Layers.Fragment
  def key(:surface_document, :surface), do: %{merge: :override, node: :surface}
  def key(:surface_document, :version), do: %{merge: :override}

  def key(:surface, key) when key in [:cells, :state, :variables, :links, :exports, :colors],
    do: %{merge: :union}

  def key(:surface, key) when key in [:name, :title, :layout], do: %{merge: :override}
  def key(_kind, _key), do: nil

  @impl Macaw.Layers.Fragment
  def kinds, do: [:surface]

  @impl Macaw.Layers.Fragment
  def wrapper(:surface), do: :surface
  def wrapper(_key), do: nil

  @impl Macaw.Layers.Fragment
  def place(:surface, contribution, _key), do: {:ok, contribution}
end
