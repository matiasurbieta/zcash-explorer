defmodule ZcashExplorerWeb.Components do
  @moduledoc """
  Function components shared by layouts and pages. LiveView 0.17: plain `~H`,
  no attr/slot declarations, `<%= if %>` and `<%= for %>`, plain `<a>`.
  """
  use Phoenix.Component

  alias ZcashExplorer.Format

  @doc """
  The status strip. `strip` is `ZcashExplorerWeb.Strip.current/0`. With nil it
  is an empty shell that app.js fills from GET /strip, so a cached page never
  carries a tip, a count or an age. The strip holds both the figures and the
  "node may be behind" warning; the `stale` class shows one of them, so app.js
  can flip it without knowing the copy. The warning is not a live region: its
  age ticks, and app.js announces the change to stale once instead.
  """
  def strip(%{strip: nil} = assigns) do
    ~H"""
    <div class="strip" data-strip-src="/strip"></div>
    """
  end

  def strip(assigns) do
    ~H"""
    <div class={["strip", @strip.stale && "stale"]} data-strip-src="/strip">
      <div class="wrap strip-row num">
        <span class="si">Tip <a href={"/blocks/#{@strip.tip}"}>#<%= Format.int(@strip.tip) %></a> · <.age strip={@strip} /> ago <span class="z">(target 25 s)</span></span>
        <span class="si">Final up to <a href={"/blocks/#{@strip.final}"}>#<%= Format.int(@strip.final) %></a></span>
        <%= if @strip.mempool do %>
          <span class="si">Mempool <a href="/mempool"><%= Format.int(@strip.mempool.count) %> tx</a><%= if @strip.mempool.count > 0 do %> · <%= Format.kb(@strip.mempool.bytes) %><% end %></span>
        <% end %>
        <%= if @strip.shielded do %>
          <span class="si">Shielded <b><%= @strip.shielded %></b></span>
        <% end %>
        <%= if @strip.peers do %>
          <span class="si"><%= Format.int(@strip.peers) %> <%= if @strip.peers == 1, do: "peer", else: "peers" %></span>
        <% end %>
      </div>
      <div class="wrap strip-row strip-warn">
        <svg class="ic" width="16" height="16" viewBox="0 0 16 16" aria-hidden="true"><path d="M8 2 14.5 13.5h-13z"></path><path d="M8 6.5v3M8 11.5h.01"></path></svg><span>The node may be behind: last block <.age strip={@strip} /> ago (target 25 s). Figures may be out of date.</span>
      </div>
    </div>
    """
  end

  # data-age is the age the server saw; app.js counts on from it, so a device
  # with a wrong clock still shows the right age.
  defp age(assigns) do
    ~H"""
    <time datetime={@strip.time} data-age={@strip.age}><%= Format.age(@strip.age) %></time>
    """
  end

  @doc "`zat` as ZEC with 8 decimals, the trailing zeros muted. The caller adds the unit."
  def zec(assigns) do
    {significant, zeros} = Format.zec(assigns.zat)
    assigns = assign(assigns, significant: significant, zeros: zeros)

    ~H"""
    <%= @significant %><%= if @zeros != "" do %><span class="z"><%= @zeros %></span><% end %>
    """
  end
end
