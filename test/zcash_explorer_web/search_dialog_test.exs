defmodule ZcashExplorerWeb.SearchDialogTest do
  @moduledoc """
  The search dialog (Phase 14): a <dialog> in the root layout that app.js
  opens over the header's GET form. app.js reads what is typed with a copy of
  `SearchController.classify/1`; these tests keep the two in step without a
  JS runtime. `scripts/search-classify-check.mjs` runs the same samples
  through the JS copy.
  """
  use ZcashExplorerWeb.ConnCase, async: true

  alias ZcashExplorerWeb.SearchController

  @app_js File.read!("priv/static/js/app.js")
  @controller File.read!("lib/zcash_explorer_web/controllers/search_controller.ex")

  defp page(conn), do: html_response(get(conn, "/privacy.html"), 200)

  defp dialog(html) do
    [_, rest] = String.split(html, ~s(<dialog class="sd" id="sd"), parts: 2)
    rest |> String.split("</dialog>") |> hd()
  end

  describe "classify/1 and its copy in app.js" do
    test "classify/1 reads every sample as the shared file says" do
      for [q, type] <- Jason.decode!(File.read!("test/fixtures/search_samples.json")) do
        got =
          case SearchController.classify(q) do
            {:key, kind} -> Atom.to_string(kind)
            shape -> Atom.to_string(shape)
          end

        assert {q, got} == {q, type}
      end
    end

    test "app.js carries the controller's patterns, character for character" do
      [_, js, _] = String.split(@app_js, ~r{// classify:(start|end)}, parts: 3)
      pattern = fn sigil -> Regex.compile!(sigil <> ~S"/(\^[^/\n]+)/(i?)") end

      in_js = Regex.scan(pattern.(""), js, capture: :all_but_first)
      in_ex = Regex.scan(pattern.("~r"), @controller, capture: :all_but_first)

      assert length(in_ex) == 16
      assert Enum.sort(in_js) == Enum.sort(in_ex)
      # The words a key is looked for in.
      assert js =~ "/[^0-9A-Za-z-]+/"
      assert @controller =~ "~r/[^0-9A-Za-z-]+/"
    end

    test "each names the other" do
      assert @app_js =~ "search_controller.ex"
      assert @controller =~ "priv/static/js/app.js"
    end
  end

  describe "the dialog" do
    test "is on every page, closed, around a GET form to /search", %{conn: conn} do
      for html <- [page(conn), html_response(get(conn, "/search?q=xyz"), 404)] do
        d = dialog(html)
        refute html =~ ~r/<dialog[^>]* open/
        assert d =~ ~s(<form action="/search")

        assert d =~
                 ~r/<input id="sd-q" name="q" type="text" role="combobox"[^>]* aria-controls="sd-list"/

        assert d =~ ~s(for="sd-q")
      end
    end

    test "the header form is what it was: it works with scripts off", %{conn: conn} do
      html = page(conn)

      assert html =~
               ~s(<form class="search" role="search" aria-label="Site search" action="/search">)

      assert html =~ ~s(<input id="q" name="q" type="search")
      # Without JS the phone Search button still opens the panel the form is in.
      assert html =~ ~r/<button[^>]* popovertarget="hdr-menu" aria-label="Search" data-search>/
    end

    test "tells a screen reader the type, the key refusal and the options", %{conn: conn} do
      d = dialog(page(conn))
      assert d =~ ~s(id="sd-type" role="status")
      assert d =~ ~s(id="sd-alert" role="alert")
      assert d =~ ~s(id="sd-list" role="listbox")
      assert d =~ ~s(role="group" aria-labelledby=)
      # Every option says whether it is selected; the formats cannot be.
      options = Regex.scan(~r/<[a-z]+[^>]* role="option"[^>]*>/, d) |> List.flatten()
      assert length(options) >= 14
      assert Enum.all?(options, &(&1 =~ "aria-selected="))
      assert Enum.count(options, &(&1 =~ ~s(aria-disabled="true"))) == 5
    end

    test "names the five shapes classify/1 routes, with this network's prefixes", %{conn: conn} do
      d = dialog(page(conn))

      assert Regex.scan(~r/data-fmt="([a-z]+)"/, d, capture: :all_but_first) |> List.flatten() ==
               ~w(height hash transparent shielded unified)

      assert d =~ "tex1…"
      refute d =~ "utest1…"
    end

    test "the Try chips and the G keys go to pages that exist", %{conn: conn} do
      d = dialog(page(conn))
      refute d =~ "Block at"
      refute d =~ "Toggle theme"

      keys =
        Regex.scan(~r/href="([^"]+)" data-g="([a-z])" aria-keyshortcuts="G ([A-Z])"/, d,
          capture: :all_but_first
        )

      assert Enum.map(keys, &hd/1) == ~w(/blocks /mempool /pools /upgrades /api /)
      assert Enum.all?(keys, fn [_, g, shown] -> String.upcase(g) == shown end)
      assert keys |> Enum.map(&Enum.at(&1, 1)) |> Enum.uniq() |> length() == 6

      for [href] <- Regex.scan(~r/<a[^>]* href="([^"#]+)/, d, capture: :all_but_first) do
        assert %{plug: _} =
                 Phoenix.Router.route_info(ZcashExplorerWeb.Router, "GET", href, "localhost")
      end
    end

    test "the key guard's words are Appendix B's, and only in app.js" do
      assert @app_js =~ ~s( key. Search does not take keys, and nothing was sent.)
    end

    test "a key is never among the recent searches app.js keeps" do
      [_, remember] = String.split(@app_js, "function remember(", parts: 2)
      assert remember |> String.split("\n  }\n") |> hd() =~ ~r/unknown\|viewing\|spending/
    end
  end
end
