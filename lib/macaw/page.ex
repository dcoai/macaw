defmodule Macaw.Page do
  @moduledoc """
  A page: the final browser document at one URL (spec/06 §1). It owns its title and its
  one `<h1>`, its template stack, the regions it fills with surfaces, and the params it
  accepts.

      {:ok, page} =
        Macaw.Page.new(
          name: "service",
          path: "/service/:service",
          title: "Service",
          h1: "Service",
          template: ["site"],
          regions: %{"main" => ["service_overview"]},
          params: %{"service" => %{type: :category}}
        )

  A page is a document whose value is a term, read from JSON through the kernel's gates,
  as a surface is: its value is `%{version: v, page: node}` (`to_map/1`), judged as terms
  by `from_map/2`, and its JSON form `{"$version": v, "page": {…}}` is an adapter at the
  edge (`to_json/1`, `from_json/2`).

  `validate/3` is its static pass: its stack, its fills, its one `main`, each surface known
  and valid, and its plans, the union of its components' declarations. Its params are read
  from a request by `match/2` and `params/2`, before anything renders, an illegal value a
  `404`-class refusal (spec/06 §5).

  It holds no process and reads no clock. Names are strings, an atom read as its spelling;
  no atom is made from a document.
  """

  @behaviour Macaw.Layers.Document
  @behaviour Macaw.Base.Version
  @behaviour Macaw.Layers.Form

  import Kernel, except: [node: 1]

  alias Macaw.Base.{Fault, Names, Version}
  alias Macaw.Layers.{Document, Form}
  alias Macaw.Layers.Color.Form, as: ColorForm
  alias Macaw.Page.{Param, Words}

  @enforce_keys [:name, :path, :title, :h1, :template]
  defstruct name: nil,
            path: nil,
            title: nil,
            h1: nil,
            template: [],
            regions: %{},
            params: %{},
            read: nil

  @typedoc "One surface a region holds, in its flow."
  @type entry :: %{surface: String.t()}

  @type t :: %__MODULE__{
          name: String.t(),
          path: String.t(),
          title: String.t(),
          h1: String.t(),
          template: [String.t(), ...],
          regions: %{String.t() => [entry(), ...]},
          params: %{String.t() => map()},
          read: read() | nil
        }

  @typedoc """
  What a request reads of the page, built by `new/1` once (#417), never per request: its
  params as the parameters `params/2` judges values by, its path pattern's segments (`nil`
  for `/`), and each `values_from` param's `{source, field}`.
  """
  @type read :: %{
          parameters: %{String.t() => Macaw.Data.Parameter.t()},
          segments: [String.t()] | nil,
          values_from: %{String.t() => {String.t(), String.t()}}
        }

  @keys [:name, :path, :title, :h1, :template, :regions, :params]
  @required [:name, :path, :title, :h1, :template]
  @name ~r/\A[a-z][a-z0-9_]*\z/
  @literal ~r/\A[a-z0-9_.\-]+\z/
  @bad_escape ~r/%(?![0-9A-Fa-f]{2})/

  @doc """
  A page from a keyword list or a map with atom keys: `{:ok, page}` or every fault at
  once, by path from the page, in the kernel's order (spec/06 §1.1).

      iex> {:ok, page} = Macaw.Page.new(name: :home, path: "/", title: "Home", h1: "Home", template: [:site], regions: %{main: [:welcome]})
      iex> page.regions
      %{"main" => [%{surface: "welcome"}]}
      iex> Macaw.Page.new(name: "home", path: "/p/:id", title: "", template: [])
      {:error, [{[:h1], :required}, {[:path], {:undeclared_param, "id"}}, {[:template], {:type, {:list, :name}}}, {[:title], {:type, :string}}]}
  """
  @spec new(keyword() | map()) :: {:ok, t()} | {:error, [Fault.t(), ...]}
  def new(attrs) when is_list(attrs) do
    if Keyword.keyword?(attrs), do: new(Map.new(attrs)), else: {:error, [{[], {:type, :map}}]}
  end

  def new(%{} = attrs) when not is_struct(attrs) do
    unknown = for key <- Map.keys(attrs), key not in @keys, do: {[key], :unknown_key}
    required = for key <- @required, not Map.has_key?(attrs, key), do: {[key], :required}

    {name, n} = name(Map.get(attrs, :name), [:name])
    {title, t} = text(Map.get(attrs, :title), [:title])
    {h1, h} = text(Map.get(attrs, :h1), [:h1])
    {path, path_params, p} = path(Map.get(attrs, :path))
    {template, tm} = template(Map.get(attrs, :template))
    {regions, r} = regions(Map.get(attrs, :regions, %{}))
    {params, pa} = Param.build(Map.get(attrs, :params, %{}), path_params)

    undeclared =
      for param <- Enum.uniq(path_params),
          is_map(Map.get(attrs, :params, %{})),
          not declared?(Map.get(attrs, :params, %{}), param),
          do: {[:path], {:undeclared_param, param}}

    case Fault.sort(unknown ++ required ++ n ++ t ++ h ++ p ++ undeclared ++ tm ++ r ++ pa) do
      [] ->
        {:ok,
         %__MODULE__{
           name: name,
           path: path,
           title: title,
           h1: h1,
           template: template,
           regions: regions,
           params: params,
           read: read(path, params)
         }}

      faults ->
        {:error, faults}
    end
  end

  def new(_other), do: {:error, [{[], {:type, :map}}]}

  # What a request reads of the page, built once.
  defp read(path, params) do
    %{
      parameters: Map.new(params, fn {name, param} -> {name, Param.parameter(param)} end),
      segments: segments(path),
      values_from:
        for {name, %{values_from: from}} <- params, into: %{} do
          [source, field] = String.split(from, ".")
          {name, {source, field}}
        end
    }
  end

  defp segments("/"), do: nil
  defp segments("/" <> pattern), do: String.split(pattern, "/")

  # The page's read, `new/1`'s, or built now for a page made some other way.
  defp read_of(%__MODULE__{read: nil} = page), do: read(page.path, page.params)
  defp read_of(%__MODULE__{read: read}), do: read

  defp declared?(params, name),
    do: Enum.any?(Map.keys(params), &(Names.name(&1) == name))

  defp name(nil, _path), do: {nil, []}

  defp name(given, path) do
    spelled = Names.name(given)
    if name?(spelled), do: {spelled, []}, else: {nil, [{path, {:type, :name}}]}
  end

  defp name?(name), do: is_binary(name) and Regex.match?(@name, name)

  defp text(nil, _path), do: {nil, []}
  defp text(text, _path) when is_binary(text) and text != "", do: {text, []}
  defp text(_other, path), do: {nil, [{path, {:type, :string}}]}

  # The path, its path params in order, and its faults: segments from the root, each a
  # literal or `:param`, a param named once.
  defp path(nil), do: {nil, [], []}
  defp path("/"), do: {"/", [], []}

  defp path("/" <> rest = path) do
    segments = String.split(rest, "/")

    if Enum.all?(segments, &segment?/1) do
      params = for ":" <> name <- segments, do: name
      twice = Enum.uniq(params -- Enum.uniq(params))
      {path, params, for(name <- twice, do: {[:path], {:duplicate, name}})}
    else
      {nil, [], [{[:path], {:type, :path}}]}
    end
  end

  defp path(_other), do: {nil, [], [{[:path], {:type, :path}}]}

  defp segment?(":" <> name), do: name?(name)
  defp segment?(literal), do: Regex.match?(@literal, literal)

  defp template([_ | _] = names) do
    {read, faults} =
      names
      |> Enum.with_index()
      |> Enum.reduce({[], []}, fn {given, i}, {read, faults} ->
        spelled = Names.name(given)

        cond do
          not name?(spelled) -> {read, faults ++ [{[:template, i], {:type, :name}}]}
          spelled in read -> {read, faults ++ [{[:template, i], {:duplicate, spelled}}]}
          true -> {read ++ [spelled], faults}
        end
      end)

    {read, faults}
  end

  defp template(nil), do: {[], []}
  defp template(_other), do: {[], [{[:template], {:type, {:list, :name}}}]}

  defp regions(%{} = regions) when not is_struct(regions) do
    Enum.reduce(regions, {%{}, []}, fn {given, fill}, {acc, faults} ->
      spelled = Names.name(given)

      cond do
        not name?(spelled) -> {acc, faults ++ [{[:regions, given], {:type, :name}}]}
        true -> fill(spelled, fill, acc, faults)
      end
    end)
  end

  defp regions(_other), do: {%{}, [{[:regions], {:type, :map}}]}

  defp fill(region, [_ | _] = entries, acc, faults) do
    {read, more} =
      entries
      |> Enum.with_index()
      |> Enum.reduce({[], []}, fn {entry, i}, {read, more} ->
        case entry(entry, [:regions, region, i]) do
          {:ok, entry} -> {read ++ [entry], more}
          {:error, f} -> {read, more ++ f}
        end
      end)

    {Map.put(acc, region, read), faults ++ more}
  end

  defp fill(region, _other, acc, faults),
    do: {acc, faults ++ [{[:regions, region], {:type, :list}}]}

  defp entry(%{} = entry, path) when not is_struct(entry) do
    unknown = for key <- Map.keys(entry), key != :surface, do: {path ++ [key], :unknown_key}

    {surface, s} =
      case Map.fetch(entry, :surface) do
        :error -> {nil, [{path ++ [:surface], :required}]}
        {:ok, nil} -> {nil, [{path ++ [:surface], {:type, :name}}]}
        {:ok, given} -> name(given, path ++ [:surface])
      end

    case unknown ++ s do
      [] -> {:ok, %{surface: surface}}
      faults -> {:error, faults}
    end
  end

  defp entry(given, path) do
    spelled = Names.name(given)
    if name?(spelled), do: {:ok, %{surface: spelled}}, else: {:error, [{path, {:type, :entry}}]}
  end

  # -- params ------------------------------------------------------------------------------

  @doc """
  The path params of a request's path, when the page's path matches it: `{:ok,
  path_params}`, each segment decoded from its URL encoding by name, or `:error`
  (spec/06 §5, page params).

      iex> {:ok, page} = Macaw.Page.new(name: "service", path: "/service/:service", title: "S", h1: "S", template: ["site"], params: %{"service" => %{type: :category}})
      iex> Macaw.Page.match(page, "/service/api%20gateway")
      {:ok, %{"service" => "api gateway"}}
      iex> Macaw.Page.match(page, "/services")
      :error
  """
  @spec match(t(), String.t()) :: {:ok, %{String.t() => String.t()}} | :error
  def match(%__MODULE__{path: "/"}, "/"), do: {:ok, %{}}
  def match(%__MODULE__{path: "/"}, _other), do: :error

  def match(%__MODULE__{} = page, "/" <> given) do
    pattern = read_of(page).segments
    given = String.split(given, "/")

    if length(pattern) == length(given) do
      Enum.zip(pattern, given)
      |> Enum.reduce_while({:ok, %{}}, fn
        {":" <> name, segment}, {:ok, acc} ->
          if segment != "" and not Regex.match?(@bad_escape, segment),
            do: {:cont, {:ok, Map.put(acc, name, URI.decode(segment))}},
            else: {:halt, :error}

        {literal, literal}, acc ->
          {:cont, acc}

        _other, _acc ->
          {:halt, :error}
      end)
    else
      :error
    end
  end

  def match(%__MODULE__{}, _other), do: :error

  @doc """
  The page's params from a request's values, before anything renders (spec/06 §5):
  `{:ok, params}`, every declared param by name with its default filled in, or
  `{:not_found, faults}`, a `404`-class refusal, never a component's fault. `given` is the
  path's and the query's values by name: a string is read as the URL's text for the
  param's type, the empty string not given; any other term is judged as the value it is.
  A name the page doesn't declare is left alone.

      iex> {:ok, page} = Macaw.Page.new(name: "list", path: "/list", title: "L", h1: "L", template: ["site"], params: %{"limit" => %{type: :number, default: 10}, "order" => %{type: :category, values: ["asc", "desc"]}})
      iex> Macaw.Page.params(page, %{"order" => "desc", "limit" => "25", "sort" => "x"})
      {:ok, %{"limit" => 25, "order" => "desc"}}
      iex> Macaw.Page.params(page, %{"order" => "up", "limit" => "many"})
      {:not_found, [{["limit"], {:type, :number}}, {["order"], {:enum, ["asc", "desc"]}}]}
  """
  @spec params(t(), map()) :: {:ok, map()} | {:not_found, [Fault.t(), ...]}
  def params(%__MODULE__{params: params} = page, given),
    do: Param.read(params, read_of(page).parameters, given)

  @doc """
  The params whose legal values come from data, `%{name => {source, field}}`: the hook a
  request-time check reads (spec/06 §5, spec/07 §2.2). `params/2` judges such a param's
  type and nothing more, and `check/3` its value against the source's current values.

      iex> {:ok, page} = Macaw.Page.new(name: "service", path: "/service/:service", title: "S", h1: "S", template: ["site"], params: %{"service" => %{type: :category, values_from: "services.name"}})
      iex> Macaw.Page.values_from(page)
      %{"service" => {"services", "name"}}
  """
  @spec values_from(t()) :: %{String.t() => {String.t(), String.t()}}
  def values_from(%__MODULE__{} = page), do: read_of(page).values_from

  @doc """
  The request-time check of the page's params (spec/07 §2.2, spec/06 §5), before anything
  renders: each param whose legal values come from data (`values_from/1`) and whose value
  isn't `nil` against its source's current values, read through the host's source with
  the request's viewer, or through its `Macaw.Surface.Reader` given as `manager:` (#443).
  Each `{source, field}` is read once, however many params take their values from it.
  `params` are the values `params/2` answered.

  It answers `{:ok, params}`; `{:not_found, faults}`, a `404`-class refusal as `params/2`'s
  is, each illegal value `{[name], {:not_allowed, value}}`; or `{:error, faults}` when the
  check can't be made, which a host answers as a server's fault, never a `404`: a source
  the host doesn't give `{[name], {:unknown_source, source}}`, one it gives malformed
  `{:bad_source, source}`, a field it doesn't describe `{:unknown_field, field}`, a source
  that can't answer now `{:unavailable, why}`, and a bad env by key, as
  `Macaw.Surface.legal/2` judges it (`sources:` and `now:` required, `viewer:`,
  `timeout:` and `manager:` optional).

      iex> {:ok, page} = Macaw.Page.new(name: "service", path: "/service/:service", title: "S", h1: "S", template: ["site"], params: %{"service" => %{type: :category, values_from: "services.host"}})
      iex> sources = %{"services" => {%Macaw.Test.Rows{rows: [%{"t" => ~U[2026-11-18 12:00:00Z], "v" => 1, "host" => "api"}]}, nil}}
      iex> Macaw.Page.check(page, %{"service" => "api"}, sources: sources, now: ~U[2026-11-18 12:05:00Z])
      {:ok, %{"service" => "api"}}
      iex> Macaw.Page.check(page, %{"service" => "web"}, sources: sources, now: ~U[2026-11-18 12:05:00Z])
      {:not_found, [{["service"], {:not_allowed, "web"}}]}
  """
  @spec check(t(), map(), keyword()) ::
          {:ok, map()} | {:not_found, [Fault.t(), ...]} | {:error, [Fault.t(), ...]}
  def check(%__MODULE__{} = page, params, env) when is_map(params) do
    alias Macaw.Surface.Legal

    with {:ok, env} <- Legal.env(env) do
      checked =
        for {name, from} <- Enum.sort(values_from(page)),
            (value = Map.get(params, name)) != nil,
            do: {name, from, value}

      # Each `{source, field}` read once, however many params take their values from it.
      read = Legal.read(Enum.map(checked, &elem(&1, 1)), env)

      {illegal, unchecked} =
        for {name, from, value} <- checked, reduce: {[], []} do
          {illegal, unchecked} ->
            case Map.fetch!(read, from) do
              {:ok, values} ->
                if MapSet.member?(values, Legal.spelled(value)),
                  do: {illegal, unchecked},
                  else: {illegal ++ [{[name], {:not_allowed, value}}], unchecked}

              {:error, reason} ->
                {illegal, unchecked ++ [{[name], reason}]}
            end
        end

      cond do
        unchecked != [] -> {:error, unchecked}
        illegal != [] -> {:not_found, illegal}
        true -> {:ok, params}
      end
    end
  end

  @doc """
  The URL of the page at its params (spec/06 §5): `{:ok, url}`, its path with each path
  param's text in place, then each other param whose value isn't its default in the
  query, in name order; or `{:not_found, faults}`, `params/2`'s faults of the values, and
  `:no_text` at a value with no text form (a theme color). `params/2` of `match/2` and the
  query of the URL reads the params back.

      iex> {:ok, page} = Macaw.Page.new(name: "service", path: "/service/:service", title: "S", h1: "S", template: ["site"], params: %{"service" => %{type: :category}, "limit" => %{type: :number, default: 10}})
      iex> Macaw.Page.href(page, %{"service" => "api gateway", "limit" => 25})
      {:ok, "/service/api%20gateway?limit=25"}
      iex> Macaw.Page.href(page, %{"service" => "api", "limit" => 10})
      {:ok, "/service/api"}
  """
  @spec href(t(), map()) :: {:ok, String.t()} | {:not_found, [Fault.t(), ...]}
  def href(%__MODULE__{} = page, given) do
    with {:ok, href, _values} <- href_values(page, given), do: {:ok, href}
  end

  # The URL and the params it was written from, read once: `href/2`'s, and a step's.
  defp href_values(page, given) do
    with {:ok, values} <- params(page, given) do
      texts =
        Map.new(values, fn {name, value} ->
          source = %Macaw.State.Source{type: Map.fetch!(page.params, name).type}
          {name, if(value == nil, do: {:ok, ""}, else: Macaw.State.Text.write(source, value))}
        end)

      case for({name, :error} <- texts, do: {[name], :no_text}) do
        [] ->
          texts = Map.new(texts, fn {name, {:ok, text}} -> {name, text} end)
          {:ok, url(page, texts, values), values}

        faults ->
          {:not_found, Enum.sort(faults)}
      end
    end
  end

  defp url(page, texts, values) do
    path =
      page.path
      |> String.split("/")
      |> Enum.map_join("/", fn
        ":" <> name -> URI.encode(Map.fetch!(texts, name), &URI.char_unreserved?/1)
        literal -> literal
      end)

    query =
      for {name, param} <- Enum.sort(page.params),
          not String.contains?(page.path, ":" <> name),
          Map.fetch!(values, name) != Map.get(param, :default),
          Map.fetch!(values, name) != nil,
          do: {name, Map.fetch!(texts, name)}

    if query == [], do: path, else: path <> "?" <> URI.encode_query(query, :rfc3986)
  end

  @doc """
  The navigation steps an event takes (spec/06 §5): `{:ok, steps}`, each `navigate`
  action of the event's cell on the event's name, in declared order, `%{to: page, params:
  params, href: url}`, its params read from the event and judged against the target's as
  `params/2` judges them, and `href` the target's URL at them; or `{:error, faults}` with
  no step taken. The library never navigates: the host performs each step (macaw_live
  01 §9). The view change the same event makes is `Macaw.State.apply/2`'s.

  Its faults: an event whose instance is no cell of the page, `{[:instance],
  {:unknown_instance, instance}}`; a value the target refuses, at `[:actions, i, :params,
  name]`, `i` the action's index among the cell's actions.
  """
  @spec steps(Macaw.Page.Validated.t(), Macaw.Data.Event.t()) ::
          {:ok, [%{to: String.t(), params: map(), href: String.t()}]}
          | {:error, [Fault.t(), ...]}
  def steps(%Macaw.Page.Validated{} = validated, %Macaw.Data.Event{} = event) do
    case Map.fetch(validated.navigations, event.instance) do
      :error ->
        {:error, [{[:instance], {:unknown_instance, event.instance}}]}

      {:ok, navigates} ->
        {steps, faults} =
          for %{on: on} = action <- navigates, on == event.name, reduce: {[], []} do
            {steps, faults} ->
              case step(Map.fetch!(validated.targets, action.navigate), action, event) do
                {:ok, step} -> {steps ++ [step], faults}
                {:error, more} -> {steps, faults ++ more}
              end
          end

        if faults == [], do: {:ok, steps}, else: {:error, Fault.sort(faults)}
    end
  end

  defp step(target, action, event) do
    given =
      for {name, value} <- action.params, into: %{} do
        case value do
          {:event, path} -> {name, Macaw.State.Apply.read(event, path)}
          literal -> {name, literal}
        end
      end
      |> Map.reject(fn {_name, value} -> value == nil end)

    case href_values(target, given) do
      {:ok, href, params} ->
        {:ok, %{to: target.name, params: params, href: href}}

      {:not_found, faults} ->
        {:error,
         for({path, reason} <- faults, do: {[:actions, action.index, :params | path], reason})}
    end
  end

  # -- validation --------------------------------------------------------------------------

  @doc """
  The page's static pass (spec/06 §1.2): `{:ok, %Macaw.Page.Validated{}}` or every fault
  at once, by path from the page. `env` is a keyword list: `surfaces:` the surfaces its
  regions may name, by name, and `sources:` the host's sources as
  `Macaw.Surface.validate/3` takes them, both required; `pages:` the pages its `navigate`
  actions may name, by name, `%{}` by default, the page itself always among them.

  It stacks the page's template, checks its fills against the stacked regions, its one
  `main`, each surface known and valid with the registry (its faults at
  `[:regions, region, i | path]`), each state that reads a page param against its params,
  and each `navigate` action's target and params against the target's (spec/06 §5), and
  gathers its plans. Each container cell's panes are resolved against `surfaces:` and
  validated where they sit, depth first, to a depth of 3 (spec/05 §5.1, §5.4): a pane's
  faults are at its path, `[…, :cells, cell, :panes, j | path]`, and a surface the page
  already holds is `{:duplicate, name}` at its `:surface`.
  """
  @spec validate(t(), Macaw.Registry.t(), keyword()) ::
          {:ok, Macaw.Page.Validated.t()} | {:error, [Fault.t(), ...]}
  def validate(%__MODULE__{} = page, %Macaw.Registry{} = registry, env),
    do: Macaw.Page.Validated.validate(page, registry, env)

  @doc """
  Every surface a validated page holds, its containers' panes among them, in page order
  (spec/05 §5.1): the regions by name, each region's surfaces in flow order, each followed
  depth first by its panes, its container cells in reading order and each one's panes in
  order.

  Each is `%{surface: name, validated: validated, at: path, depth: depth, container:
  container}`: `at` its path from the page (`[:regions, region, i]`, a pane's its
  container's `at` and `[:cells, cell, :panes, j]`), `depth` 1 for a region's and one more
  per pane, and `container` `nil` for a region's, else `%{surface:, cell:, pane:}`. A pane
  is listed shown or not: what holds state and computes reads this, and only rendering
  waits for a pane to show (spec/05 §5.2).
  """
  @spec surfaces(Macaw.Page.Validated.t()) :: [Macaw.Page.Validated.entry()]
  def surfaces(%Macaw.Page.Validated{surfaces: surfaces}), do: surfaces

  @doc """
  The page document shown whole, as readable data (spec/06 §1.3): `{:ok, explained}` or
  every fault at once, by key or by path from the page. It reads no source and validates
  nothing: what it shows is what the documents say, and what the host supplies.

  `explained` is `to_map/1`'s map with two keys beside `page`:

    * `surfaces`, every surface the page holds by name, its containers' panes among them,
      each `Macaw.Surface.to_map/1` of it: its cells, state, actions and controls;
    * `host`, what the host supplies, each part named and marked `host: true`, with
      `given` whether this env gives it: `sources`, each source the documents bind or the
      host gives, by name, with `bound` the paths in `explained` that bind it; `values`,
      each `{:host, key}` initial by key, as `sources` are; `registry`; `auth`, the viewer
      the host's auth answers; and `callbacks`, `"links.to"` and `"manager"`.

  Only names are read of the host's parts: a source's configuration and credentials, the
  registry's packages, the viewer, a callback and a host value never appear (macaw_data
  spec/01 §7). Without its `host` key, `from_map/2` of the page's map and
  `Macaw.Surface.from_map/2` of each surface's rebuild the page and its surfaces.

  `env` is a keyword list: `surfaces:` as `validate/3` takes it, required; `sources:` and
  `host:` maps by name, `registry:`, `viewer:`, `manager:` and `links:` as `show/2` and
  `Macaw.State.new/2` take them, each optional. Its faults: `{[], {:type, :keyword}}`,
  `{[key], :unknown_key}`, `{[key], :duplicate}`, `{[:surfaces], :required}`, `{:type,
  :map}` at a map's key, `{:type, :names}` for a map with a key that is no name (never
  echoed), `{[:registry], {:type, :registry}}`, the `manager:` and `links:` faults
  `show/2` gives; then a surface the page names that `surfaces:` doesn't hold,
  `{:unknown_surface, name}` at its `:surface`, and one that isn't a `%Macaw.Surface{}`
  `{:bad_surface, name}` there.

      iex> {:ok, page} = Macaw.Page.new(name: "home", path: "/", title: "Home", h1: "Home", template: ["site"], regions: %{"main" => ["welcome"]})
      iex> {:ok, welcome} = Macaw.Surface.build("welcome", cells: [{"macaw.table", source: "orders"}])
      iex> {:ok, explained} = Macaw.Page.explain(page, surfaces: %{"welcome" => welcome}, sources: %{"orders" => {:configured, "secret"}})
      iex> explained.host.sources
      %{"orders" => %{host: true, given: true, bound: [[:surfaces, "welcome", :surface, :cells, "table_orders", :source]]}}
      iex> Enum.sort(Map.keys(explained))
      [:host, :page, :surfaces, :version]
  """
  @spec explain(t(), keyword()) :: {:ok, map()} | {:error, [Fault.t(), ...]}
  def explain(%__MODULE__{} = page, env), do: Macaw.Page.Explain.explain(page, env)

  # -- the forms ---------------------------------------------------------------------------

  @doc "The page as its node: its keys, every name a string, `regions` and `params` only when not empty."
  @spec node(t()) :: map()
  def node(%__MODULE__{} = page) do
    %{name: page.name, path: page.path, title: page.title, h1: page.h1, template: page.template}
    |> put_unless_empty(:regions, page.regions)
    |> put_unless_empty(:params, page.params)
  end

  defp put_unless_empty(node, _key, empty) when map_size(empty) == 0, do: node
  defp put_unless_empty(node, key, value), do: Map.put(node, key, value)

  @doc "`%{version: current, page: node}`: the page's value as a document."
  @spec to_map(t()) :: %{version: pos_integer(), page: map()}
  def to_map(%__MODULE__{} = page), do: %{version: current(), page: node(page)}

  @doc """
  The JSON document, `{:ok, json}`, stamped `"$version"`, written by the JSON adapter: a
  param's default and values as their tags (a time as `$time`, an atom as `$atom`, a
  point as `$point`). A value JSON can't hold is refused at its path.
  """
  @spec to_json(t()) :: {:ok, String.t()} | {:error, [Fault.t(), ...]}
  def to_json(%__MODULE__{} = page), do: Form.to_json(%{page: node(page)}, __MODULE__)

  @doc """
  The page a document value holds, judged as terms, or every fault by path from the
  document: the version first, then the envelope (`page` and no other key), then `new/1`,
  its faults under `:page`. No form is read, so no limit applies.
  """
  @spec from_map(term(), keyword()) :: {:ok, t()} | {:error, [Fault.t(), ...]}
  def from_map(document, opts \\ [])

  def from_map(document, opts)
      when is_map(document) and not is_struct(document) and is_list(opts) do
    {version, value} = Map.pop(document, :version, current())

    with {:ok, _version} <- Version.check(%{Version.stamp() => version}, __MODULE__),
         {:ok, %{page: node}} <- Document.check(value, __MODULE__) do
      page(node)
    end
  end

  def from_map(_other, _opts), do: {:error, [{[], {:type, :map}}]}

  @doc """
  The page a JSON document holds: read through the JSON adapter (every gate, the version,
  the limits and the migration, then the value, judged), then `new/1`, every fault by path
  from the document. `limits:` as `Macaw.Layers.Form.gates/3` takes them; `vocabulary:`
  the atoms a param's default or values may spell beyond the document's own words.
  """
  @spec from_json(String.t(), keyword()) :: {:ok, t()} | {:error, [Fault.t(), ...]}
  def from_json(json, opts \\ []) when is_binary(json) do
    with {:ok, %{page: node}} <-
           Form.read(json, __MODULE__, Keyword.take(opts, [:limits, :vocabulary])),
         do: page(node)
  end

  defp page(node) do
    case new(node) do
      {:ok, page} -> {:ok, page}
      {:error, faults} -> {:error, for({path, reason} <- faults, do: {[:page | path], reason})}
    end
  end

  # -- the behaviors -----------------------------------------------------------------------

  @impl Version
  def current, do: 1

  # The line is at its first version, so no step exists yet.
  @impl Version
  def step(document, _from), do: {:ok, document}

  @doc false
  # The envelope's value: a page node, and nothing else.
  @impl Document
  def validate(document) do
    unknown = Document.unknown_keys(document, [:page])

    page =
      case Map.fetch(document, :page) do
        :error -> [{[:page], :required}]
        {:ok, node} when is_map(node) -> []
        {:ok, _other} -> [{[:page], {:type, :map}}]
      end

    case unknown ++ page do
      [] -> :ok
      faults -> {:error, Fault.sort(faults)}
    end
  end

  @impl Form
  def tags, do: Macaw.Page.Tags
  @impl Form
  def keys, do: Words.keys()
  @impl Form
  def atoms, do: Words.atoms()

  # Region and param names are strings, in name maps.
  @impl Form
  def name_map?([:page, :regions]), do: true
  def name_map?([:page, :params]), do: true
  def name_map?(_path), do: false

  @impl Form
  def encode_value({lon, lat}) when is_number(lon) and is_number(lat),
    do: {:ok, %{"$point" => [lon, lat]}}

  def encode_value(term), do: ColorForm.encode_value(term)

  @impl Form
  def decode_value("$point", [lon, lat]) when is_number(lon) and is_number(lat),
    do: {:ok, {lon, lat}}

  def decode_value("$point", _other), do: :default
  def decode_value(tag, payload), do: ColorForm.decode_value(tag, payload)
end
