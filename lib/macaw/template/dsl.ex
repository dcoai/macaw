defmodule Macaw.Template.DSL do
  @moduledoc """
  Templates and layers written in code (spec/06 §2.2, §2.3), imported by
  `use Macaw.Template`. A module defines one template or one layer:

      defmodule MyApp.Site do
        use Macaw.Template

        template :site do
          region :header, role: :banner
          region :main, role: :main, fillable: true
          param :sidebar, values: [:shown, :hidden], default: :shown
        end
      end

      defmodule MyApp.ProjectToc do
        use Macaw.Template

        layer :project_toc, on: :site do
          mask [:regions, :sidebar, :content]
          fill :sidebar, surface: :table_of_contents
        end
      end

  A template module answers `__template__/0`, the keys `Macaw.Template.new/1` takes; a
  layer module `__layer__/0`, the keys `Macaw.Template.Layer.new/1` takes. They are judged
  when the host's registry is built, so a mistake fails the boot, never a page.
  """

  @doc """
  A template named `name`, declared by its body: `region name, keys` in DOM order,
  `param name, keys`, `layout value` and `print layer`.
  """
  defmacro template(name, do: block) do
    quote do
      Module.register_attribute(__MODULE__, :macaw_template, accumulate: true)
      unquote(block)

      @doc "The template's keys, as `Macaw.Template.new/1` takes them."
      def __template__,
        do: Macaw.Template.DSL.template_keys(unquote(name), Enum.reverse(@macaw_template))
    end
  end

  @doc """
  A layer named `name` on the template `on:`, its body its operations: `hide(region)`,
  `show(region)`, `fill(region, content)`, `region(region, keys)`, `set(param, value)`,
  `order(names)`, `layout(value)`, `open_disclosures()` and `mask(path)`.
  """
  defmacro layer(name, opts, do: block), do: layer_body(name, opts, block)

  @doc "A layer written on one line: `layer :full_width, on: :site, do: hide(:sidebar)`."
  defmacro layer(name, opts) do
    {block, opts} = Keyword.pop(opts, :do)
    layer_body(name, opts, block)
  end

  defp layer_body(name, opts, block) do
    quote do
      Module.register_attribute(__MODULE__, :macaw_template, accumulate: true)
      unquote(block)

      @doc "The layer's keys, as `Macaw.Template.Layer.new/1` takes them."
      def __layer__,
        do:
          Macaw.Template.DSL.layer_keys(
            unquote(name),
            unquote(opts),
            Enum.reverse(@macaw_template)
          )
    end
  end

  @doc "A region: in a template, declared with its keys; in a layer, its keys changed."
  defmacro region(name, keys \\ []), do: entry([:region, name, keys])

  @doc "A template's param, a parameter's keys, its `type` `:category` by default."
  defmacro param(name, keys), do: entry([:param, name, keys])

  @doc "The layout: `:stack` or `{:areas, template: rows}`."
  defmacro layout(value), do: entry([:layout, value])

  @doc "A template's own print layer, by name."
  defmacro print(name), do: entry([:print, name])

  @doc "A layer hides a region."
  defmacro hide(region), do: entry([:region, region, [hidden: true]])

  @doc "A layer shows a hidden region."
  defmacro show(region), do: entry([:region, region, [hidden: false]])

  @doc "A layer fills a region with content: `fill :sidebar, surface: :toc`, or a list."
  defmacro fill(region, content), do: entry([:fill, region, content])

  @doc "A layer sets a param's value."
  defmacro set(param, value), do: entry([:set, param, value])

  @doc "A layer restates the regions' order."
  defmacro order(names), do: entry([:order, names])

  @doc "A layer opens the page's disclosures."
  defmacro open_disclosures, do: entry([:disclosures, :open])

  @doc "A layer drops a path from below before it stacks: a path, or `:all`."
  defmacro mask(path), do: entry([:mask, path])

  defp entry(entry) do
    quote do
      @macaw_template {unquote_splicing(entry)}
    end
  end

  @doc false
  def template_keys(name, entries) do
    Enum.reduce(entries, [name: name, regions: [], params: %{}], fn
      {:region, region, keys}, acc ->
        Keyword.update!(acc, :regions, &(&1 ++ [Keyword.put(keys, :name, region)]))

      {:param, param, keys}, acc ->
        Keyword.update!(acc, :params, &Map.put(&1, param, Map.new(keys)))

      {:layout, value}, acc ->
        Keyword.put(acc, :layout, value)

      {:print, layer}, acc ->
        Keyword.put(acc, :print, layer)
    end)
  end

  @doc false
  def layer_keys(name, opts, entries) do
    Enum.reduce(entries, [name: name, on: Keyword.get(opts, :on)], fn
      {:region, region, keys}, acc ->
        change(acc, region, Map.new(keys))

      {:fill, region, content}, acc ->
        change(acc, region, %{content: List.wrap(content)})

      {:set, param, value}, acc ->
        Keyword.update(acc, :params, %{param => value}, &Map.put(&1, param, value))

      {:order, names}, acc ->
        Keyword.put(acc, :order, names)

      {:layout, value}, acc ->
        Keyword.put(acc, :layout, value)

      {:disclosures, value}, acc ->
        Keyword.put(acc, :disclosures, value)

      {:mask, :all}, acc ->
        Keyword.put(acc, :mask, :all)

      {:mask, path}, acc ->
        Keyword.update(acc, :mask, [path], &(List.wrap(&1) ++ [path]))
    end)
  end

  defp change(acc, region, keys) do
    Keyword.update(acc, :regions, %{region => keys}, fn regions ->
      Map.update(regions, region, keys, &Map.merge(&1, keys))
    end)
  end
end
