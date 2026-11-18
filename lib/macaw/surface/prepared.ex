defmodule Macaw.Surface.Prepared do
  @moduledoc false
  # What each cell's component prepares once for its placement (spec/06 §3.6, #411;
  # macaw_component spec/02 §1.1): `prepare/2` of the cell's settings and its context, run
  # through `Macaw.Component.prepare/3` when the surface is validated, and kept in the
  # cell's rendering data with what it was prepared from.
  #
  # A placement's data holds while the settings and the context's stable fields
  # (`Macaw.Component.Context.stable_fields/0`) are those it was prepared from. Validation
  # prepares each cell as a render with the env's defaults and the state at its initial
  # values builds it: its settings with each bound parameter at its state's initial value,
  # and its context's instance, bindings and schemas (validation's own), the default theme,
  # the cells' default heading level, the default root font size and the initial state's
  # preferences. A render whose settings and stable fields are those receives the data as
  # it is; one whose differ (a bound parameter's new value, the viewer's units, a theme the
  # host hands) prepares again, as the contract says a host does when they change, so its
  # data is always the one its own settings and context give.

  alias Macaw.Component
  alias Macaw.Component.Context
  alias Macaw.State.{Preferences, Source}
  alias Macaw.Surface.{Cells, Judged, Validated}

  # The now a cell's context is built with when it is prepared: prepare/2 reads no now,
  # so any time serves, and none is read from a clock.
  @epoch ~U[1970-01-01 00:00:00Z]

  @typedoc """
  A cell's prepared data with what it was prepared from: its settings, its context's stable
  fields that rendering doesn't hold already (theme, heading level, root font size,
  preferences), and the data.
  """
  @type t :: {map(), {term(), pos_integer(), number(), map()}, term()}

  @doc false
  # Each cell of `validated` prepared, into its rendering data: `{:ok, validated}`, or the
  # components' faults, at `[:cells, name | path]`, every one at once.
  @spec build(Validated.t()) :: {:ok, Validated.t()} | {:error, [Macaw.Layers.Fault.t(), ...]}
  def build(%Validated{} = validated) do
    values = initial(validated)
    env = Judged.defaults() ++ [now: @epoch, preferences: Preferences.context(values)]
    level = Cells.level(validated, env[:heading_level])

    prepared =
      for name <- validated.order do
        settings = Cells.settings(validated, name, env, values)
        context = Cells.context(validated, name, env, level)
        module = Map.fetch!(validated.cells, name).module

        case Component.prepare(module, settings, context) do
          {:ok, data} -> {:ok, name, {settings, stable(context), data}}
          {:error, faults} -> {:error, for({path, r} <- faults, do: {[:cells, name | path], r})}
        end
      end

    case for({:error, faults} <- prepared, fault <- faults, do: fault) do
      [] ->
        rendering =
          Enum.reduce(prepared, validated.rendering, fn {:ok, name, kept}, rendering ->
            Map.update!(rendering, name, &Map.put(&1, :prepared, kept))
          end)

        {:ok, %{validated | rendering: rendering}}

      faults ->
        {:error, faults}
    end
  end

  @doc false
  # The data a cell renders with: its prepared data while its settings and stable fields
  # are those it was prepared from, else prepared again for them, `{:ok, data}` or the
  # component's faults.
  @spec fetch(t(), module(), map(), Context.t()) ::
          {:ok, term()} | {:error, [Macaw.Layers.Fault.t(), ...]}
  def fetch(
        {settings, {theme, level, font, preferences}, data},
        _module,
        settings,
        %Context{
          theme: theme,
          heading_level: level,
          root_font_size: font,
          preferences: preferences
        }
      ),
      do: {:ok, data}

  def fetch(_prepared, module, settings, context),
    do: Component.prepare(module, settings, context)

  # The state's values known without a host: each source's literal initial value. One the
  # host or the page gives is left out, as a value a state lacks leaves its parameter at
  # its default; a render given it prepares again.
  defp initial(%Validated{state: state}) do
    for {name, %Source{initial: initial}} <- state,
        initial != nil and not match?({from, _} when from in [:host, :param], initial),
        into: %{},
        do: {name, initial}
  end

  # The stable fields rendering doesn't hold already: instance, bindings and schemas are
  # validation's, the same in every context of the cell.
  defp stable(%Context{} = context),
    do: {context.theme, context.heading_level, context.root_font_size, context.preferences}
end
