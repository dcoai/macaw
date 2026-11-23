defmodule Macaw.Builtin do
  @moduledoc """
  The core's built-in components, a package like any other (spec/05 §6): a host enables
  it by listing it, `Macaw.Registry.new!([Macaw.Builtin, …])`, and it is never enabled
  implicitly.

    * `Macaw.Builtin.Table`, `"macaw.table"`: an HTML table of whole rows.
    * `Macaw.Builtin.StatusGrid`, `"macaw.status_grid"`: one tile per thing, showing its state.
    * `Macaw.Builtin.Stat`, `"macaw.stat"`: one number from a slot's rows.
    * `Macaw.Builtin.Meter`, `"macaw.meter"`: one number against its range.
    * `Macaw.Builtin.Record`, `"macaw.record"`: one row as a definition list.
    * `Macaw.Builtin.Feed`, `"macaw.feed"`: time-ordered rows, newest first.
    * `Macaw.Builtin.Tabs`, `"macaw.tabs"`: a container of panes, one shown at a time.
    * `Macaw.Builtin.Drawer`, `"macaw.drawer"`: one pane behind a toggle.
    * `Macaw.Builtin.Accordion`, `"macaw.accordion"`: panes as disclosures, one open at a time.
    * `Macaw.Builtin.Split`, `"macaw.split"`: two panes with a separator between.
    * `Macaw.Builtin.Sort`, `"macaw.sort"`: a choice of a table's sort field and order.
    * `Macaw.Builtin.Filter`, `"macaw.filter"`: a choice of one value of one field.
    * `Macaw.Builtin.ThemeSwitch`, `"macaw.theme_switch"`: a choice of the viewer's theme.
    * `Macaw.Builtin.AddForm`, `"macaw.add_form"`: a form adding a row to the visitor's
      overlay of a source.
    * `Macaw.Builtin.Reset`, `"macaw.reset"`: one button taking the page back to its start.
  """

  @doc "The package's members."
  @spec __members__() :: [module()]
  def __members__,
    do: [
      Macaw.Builtin.Table,
      Macaw.Builtin.StatusGrid,
      Macaw.Builtin.Stat,
      Macaw.Builtin.Meter,
      Macaw.Builtin.Record,
      Macaw.Builtin.Feed,
      Macaw.Builtin.Tabs,
      Macaw.Builtin.Drawer,
      Macaw.Builtin.Accordion,
      Macaw.Builtin.Split,
      Macaw.Builtin.Sort,
      Macaw.Builtin.Filter,
      Macaw.Builtin.ThemeSwitch,
      Macaw.Builtin.AddForm,
      Macaw.Builtin.Reset
    ]
end
