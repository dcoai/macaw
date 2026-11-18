defmodule Macaw.Registry.Templates do
  @moduledoc false
  # The registry's templates, layers and presets (spec/12 §1.1, spec/07 §1): each package's
  # members answering `__template__/0`, `__layer__/0` or `__preset__/0`, built as the
  # registry is, every fault at once.

  alias Macaw.Template
  alias Macaw.Template.Layer

  def build(packages) do
    members =
      for package <- packages,
          Code.ensure_loaded?(package),
          function_exported?(package, :__members__, 0),
          module <- package.__members__(),
          Code.ensure_loaded?(module),
          kind = kind(module),
          kind != nil,
          do: {kind, module, package}

    {built, faults} =
      Enum.reduce(members, {[], []}, fn {kind, module, package}, {built, faults} ->
        case build(kind, module) do
          {:ok, value} ->
            {built ++ [{kind, value, module, package}], faults}

          {:error, more} ->
            {built, faults ++ for({p, r} <- more, do: {[package, module | p], r})}
        end
      end)

    {presets, built} = Enum.split_with(built, &(elem(&1, 0) == :preset))

    duplicates =
      for {name, [_, _ | _] = same} <-
            Enum.group_by(built, &elem(&1, 1).name, &{elem(&1, 2), elem(&1, 3)}),
          do: {[], {:duplicate_template, name, same}}

    duplicate_presets =
      for {name, [_, _ | _] = same} <-
            Enum.group_by(presets, &elem(&1, 1).name, &{elem(&1, 2), elem(&1, 3)}),
          do: {[], {:duplicate_preset, name, same}}

    templates = for {:template, t, _m, _p} <- built, into: %{}, do: {t.name, t}
    layers = for {:layer, l, _m, _p} <- built, into: %{}, do: {l.name, l}

    unknown_on =
      for {:layer, l, module, package} <- built,
          not Map.has_key?(templates, l.on),
          do: {[package, module, :on], {:unknown_template, l.on}}

    unknown_print =
      for {:template, t, module, package} <- built,
          t.print != nil,
          not match?(%{on: on} when on == t.name, Map.get(layers, t.print)),
          do: {[package, module, :print], {:unknown_layer, t.print}}

    {templates, layers, presets,
     faults ++ duplicates ++ duplicate_presets ++ unknown_on ++ unknown_print}
  end

  defp kind(module) do
    cond do
      function_exported?(module, :__template__, 0) -> :template
      function_exported?(module, :__layer__, 0) -> :layer
      function_exported?(module, :__preset__, 0) -> :preset
      true -> nil
    end
  end

  defp build(:template, module), do: Template.new(module.__template__())
  defp build(:layer, module), do: Layer.new(module.__layer__())
  defp build(:preset, module), do: Macaw.Preset.new(module.__preset__())
end
