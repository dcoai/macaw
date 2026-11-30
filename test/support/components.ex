defmodule Macaw.Test.Note do
  @moduledoc false
  # A pure component with no slots: a paragraph of its text setting.
  use Macaw.Component,
    name: "test.note",
    kinds: [:content, :navigation],
    hooks: %{"Note" => "test/support/hooks/note.js"}

  @impl true
  def parameters, do: %{"text" => %{type: :text, default: "Hello"}}

  @impl true
  def render(:navigation, assigns),
    do: {:safe, ~s(<nav aria-label="Notes"><a href="/">#{assigns.settings["text"]}</a></nav>)}

  def render(:content, assigns) do
    case assigns.drawn do
      :live ->
        {:safe,
         [
           "<p>",
           Phoenix.HTML.html_escape(assigns.settings["text"]) |> Phoenix.HTML.safe_to_string(),
           "</p>"
         ]}

      state ->
        Macaw.Component.Drawn.render(state, assigns.context)
    end
  end
end

defmodule Macaw.Test.Other do
  @moduledoc false
  # Another component named as Note is, in another package.
  use Macaw.Component, name: "test.note", kinds: [:content]

  @impl true
  def render(:content, _assigns), do: {:safe, "<p>other</p>"}
end

defmodule Macaw.Test.Hooked do
  @moduledoc false
  # A component whose hook shares Note's name.
  use Macaw.Component,
    name: "test.hooked",
    kinds: [:content],
    hooks: %{"Note" => "test/support/hooks/other.js"}

  @impl true
  def render(:content, _assigns), do: {:safe, "<p>hooked</p>"}
end

defmodule Macaw.Test.Package do
  @moduledoc false
  def __members__, do: [Macaw.Test.Note]
end

defmodule Macaw.Test.OtherPackage do
  @moduledoc false
  def __members__, do: [Macaw.Test.Other]
end

defmodule Macaw.Test.HookedPackage do
  @moduledoc false
  def __members__, do: [Macaw.Test.Hooked]
end

defmodule Macaw.Test.Series do
  @moduledoc false
  # A pure component reading a time series: a window role and a number role.
  use Macaw.Component, name: "test.series", kinds: [:content]

  @impl true
  def parameters, do: %{"label" => %{type: :text, default: "Series"}}

  @impl true
  def declarations(_settings),
    do:
      {:ok,
       slots: %{
         "points" => %{requires: %{"x" => %{type: :time, window: true}, "y" => %{type: :number}}}
       },
       reading: :glance}

  @impl true
  def budget("points", _settings, {w, _h}), do: max(1, trunc(w / 10))

  @impl true
  def render(:content, %{drawn: :live} = assigns) do
    rows = assigns.deliveries |> Map.fetch!("points") |> Macaw.Data.Delivery.rows!()
    h = Macaw.Component.Context.heading(assigns.context, 0)
    {:safe, ~s(<#{h}>#{assigns.settings["label"]}</#{h}><p>#{length(rows)} points</p>)}
  end

  def render(:content, assigns), do: Macaw.Component.Drawn.render(assigns.drawn, assigns.context)
end

defmodule Macaw.Test.Counter do
  @moduledoc false
  # A contained component: its value counts the rows delivered to it.
  use Macaw.Component, name: "test.counter", kinds: [:content]

  @impl true
  def declarations(_settings), do: {:ok, slots: %{"rows" => %{}}, isolation: :contained}

  @impl true
  def init(_settings, context), do: %{rows: 0, size: context.size, instance: context.instance}
  @impl true
  def delivery(value, _slot, delivery),
    do: %{value | rows: value.rows + length(Macaw.Data.Delivery.rows!(delivery))}

  @impl true
  def size(value, size), do: %{value | size: size}
  @impl true
  def bound(value, _name, _new), do: value

  @impl true
  def render(:content, %{drawn: :live, value: value}), do: {:safe, "<p>#{value.rows} rows</p>"}
  def render(:content, assigns), do: Macaw.Component.Drawn.render(assigns.drawn, assigns.context)
end

defmodule Macaw.Test.SurfacePackage do
  @moduledoc false
  def __members__, do: [Macaw.Test.Note, Macaw.Test.Series, Macaw.Test.Counter]
end

defmodule Macaw.Test.Bound do
  @moduledoc false
  # A pure component that reads its rows by the fields its context binds, never by name.
  use Macaw.Component, name: "test.bound", kinds: [:content]

  alias Macaw.Component.Context

  @impl true
  def declarations(_settings),
    do:
      {:ok,
       slots: %{
         "points" => %{
           requires: %{
             "x" => %{type: :time, window: true},
             "y" => %{type: :number},
             "label" => %{type: :category, optional: true}
           }
         }
       }}

  @impl true
  def render(:content, %{drawn: :live} = assigns) do
    ctx = assigns.context
    {x, y} = {Context.field(ctx, "points", "x"), Context.field(ctx, "points", "y")}
    rows = assigns.deliveries |> Map.fetch!("points") |> Macaw.Data.Delivery.rows!()
    sum = rows |> Enum.map(&Map.fetch!(&1, y)) |> Enum.sum()

    {:safe,
     ~s(<p>x=#{x} y=#{y} label=#{inspect(Context.field(ctx, "points", "label"))} unit=#{inspect(Context.unit(ctx, "points", y))} sum=#{sum}</p>)}
  end

  def render(:content, assigns), do: Macaw.Component.Drawn.render(assigns.drawn, assigns.context)
end

defmodule Macaw.Test.BoundCounter do
  @moduledoc false
  # A contained component whose value takes its bound field from the context at init.
  use Macaw.Component, name: "test.bound_counter", kinds: [:content]

  @impl true
  def declarations(_settings),
    do:
      {:ok, slots: %{"points" => %{requires: %{"y" => %{type: :number}}}}, isolation: :contained}

  @impl true
  def init(_settings, context) do
    y = Macaw.Component.Context.field(context, "points", "y")
    %{y: y, label: Macaw.Component.Context.label(context, "points", y)}
  end

  @impl true
  def delivery(value, _slot, _delivery), do: value
  @impl true
  def size(value, _size), do: value
  @impl true
  def bound(value, _name, _new), do: value

  @impl true
  def render(:content, %{drawn: :live, value: value}),
    do: {:safe, "<p>reads #{value.y} as #{value.label}</p>"}

  def render(:content, assigns), do: Macaw.Component.Drawn.render(assigns.drawn, assigns.context)
end

defmodule Macaw.Test.BoundPackage do
  @moduledoc false
  def __members__, do: [Macaw.Test.Bound, Macaw.Test.BoundCounter]
end

defmodule Macaw.Test.Styled do
  @moduledoc false
  # A pure component whose settings are terms of every data type but text. Its colors are
  # `:term` settings, as a component takes a color now data holds none (#481).
  use Macaw.Component, name: "test.styled", kinds: [:content]

  @impl true
  def parameters,
    do: %{
      "fill" => %{type: :term, default: {:color, "info"}},
      "accent" => %{type: :term, default: {:color, "info"}},
      "since" => %{type: :time, default: ~U[2026-01-01 00:00:00Z]},
      "where" => %{type: :point, default: {0, 0}},
      "agg" => %{type: :category, default: "mean"},
      "extra" => %{type: :term, default: nil}
    }

  @impl true
  def render(:content, assigns), do: Macaw.Component.Drawn.render(assigns.drawn, assigns.context)
end

defmodule Macaw.Test.StyledPackage do
  @moduledoc false
  def __members__, do: [Macaw.Test.Styled]
end

defmodule Macaw.Test.Dial do
  @moduledoc false
  # A contained component with a bindable level: its value records each level it receives
  # through bound/3, so a test sees a bound setting arrive as a transition (spec/03 §1.4).
  use Macaw.Component, name: "test.dial", kinds: [:content]

  @impl true
  def parameters, do: %{"level" => %{type: :number, default: 0, bindable: true}}

  @impl true
  def declarations(_settings), do: {:ok, isolation: :contained}

  @impl true
  def init(settings, _context), do: %{level: settings["level"], received: []}
  @impl true
  def delivery(value, _slot, _delivery), do: value
  @impl true
  def size(value, _size), do: value
  @impl true
  def bound(value, "level", new), do: %{value | level: new, received: value.received ++ [new]}

  @impl true
  def render(:content, %{value: value}),
    do:
      {:safe,
       "<p>level #{value.level}, received #{inspect(value.received, charlists: :as_lists)}</p>"}
end

defmodule Macaw.Test.Brush do
  @moduledoc false
  # A pure component that writes the standard window from its brush event, and resets it
  # with its reset event (spec/03 §1.2, §1.7.4).
  use Macaw.Component, name: "test.brush", kinds: [:content]

  @impl true
  def declarations(_settings),
    do: {:ok, events: ["brush", "reset"], writes: %{"window" => :window}}

  @impl true
  def render(:content, _assigns), do: {:safe, "<p>brush</p>"}
end

defmodule Macaw.Test.Pager do
  @moduledoc false
  # A pure component with a slot and two bindable settings, one its request reads and one
  # it doesn't: `limit` is its budget, `page` only what it draws (`Macaw.RequestReads`,
  # #441).
  use Macaw.Component, name: "test.pager", kinds: [:content]
  @behaviour Macaw.RequestReads

  @impl true
  def parameters do
    %{
      "limit" => %{type: :number, default: 10, bindable: true},
      "page" => %{type: :number, default: 0, bindable: true}
    }
  end

  @impl true
  def declarations(_settings), do: {:ok, slots: %{"rows" => %{}}}

  @impl true
  def budget("rows", %{"limit" => limit}, _size), do: max(1, trunc(limit))

  @impl Macaw.RequestReads
  def request_reads("rows"), do: ["limit"]

  @impl true
  def render(:content, %{settings: settings}), do: {:safe, "<p>page #{settings["page"]}</p>"}
end

defmodule Macaw.Test.Button do
  @moduledoc false
  # A pure control with one event and no state of its own: a page's actions say what its
  # press does, a reset among them (spec/03 §1.3). Socketless with links it is a link to
  # the view its press gives (§3.3).
  use Macaw.Component, name: "test.button", kinds: [:content]

  alias Macaw.Component.Client

  @impl true
  def declarations(_settings), do: {:ok, events: ["press"]}

  @impl true
  def render(:content, %{context: context}) do
    case Client.link(context, "press") do
      nil ->
        attrs =
          for {k, v} <- Client.event(context, "press"), do: [" ", k, ~s(="), escape(v), ~s(")]

        {:safe, [~s(<button type="button"), attrs, ">Reset</button>"]}

      href ->
        {:safe, [~s(<a href="), escape(href), ~s(">Reset</a>)]}
    end
  end

  defp escape(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end

defmodule Macaw.Test.StatePackage do
  @moduledoc false
  def __members__, do: [Macaw.Test.Dial, Macaw.Test.Brush, Macaw.Test.Pager, Macaw.Test.Button]
end

defmodule Macaw.Test.Contexts do
  @moduledoc false
  # A cell's context at a size, the one a host asks a slot's budget in
  # (`Macaw.Component.budget/4`), every other field its default.
  def at(size) do
    {:ok, context} =
      Macaw.Component.Context.new(
        mode: :socketless,
        instance: "test-cell",
        size: size,
        now: ~U[2026-01-01 00:00:00Z]
      )

    context
  end
end

defmodule Macaw.Test.Prepares do
  @moduledoc false
  # A pure component that prepares its text once for its placement (#411): upper-cased,
  # its heading level beside it, or a fault at `text` for the text "bad".
  use Macaw.Component, name: "test.prepares", kinds: [:content]

  @impl true
  def parameters, do: %{"text" => %{type: :text, default: "hello", bindable: true}}

  @impl true
  def prepare(%{"text" => "bad"}, _context), do: {:error, [{["text"], :not_prepared}]}

  def prepare(settings, context),
    do: {:ok, {String.upcase(settings["text"]), context.heading_level}}

  @impl true
  def render(:content, %{prepared: nil} = assigns),
    do:
      render(:content, %{assigns | prepared: elem(prepare(assigns.settings, assigns.context), 1)})

  def render(:content, %{prepared: {text, _level}}),
    do: {:safe, ["<p>", Phoenix.HTML.html_escape(text) |> Phoenix.HTML.safe_to_string(), "</p>"]}
end

defmodule Macaw.Test.PreparesPackage do
  @moduledoc false
  def __members__, do: [Macaw.Test.Prepares]
end
