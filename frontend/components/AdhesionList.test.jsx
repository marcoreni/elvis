// Smoke test for AdhesionList's migration off react-table v6 onto TanStackGrid
// (docs/Modernization-Roadmap.md item 13 batch 4b). No prior test file existed for this
// component. Renders one real row through the real mounted table (not a stub) to cover the
// mechanic of the diff: the fixed `data: data.adhesions || []` fallback and the new
// `totalCount={this.state.total}` prop feeding the "N results" footer.

import React from "react";
import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import i18n from "../i18n";

vi.mock("sweetalert2", () => ({
    default: { fire: vi.fn(() => Promise.resolve({})) },
}));

import AdhesionList from "./AdhesionList";

// The currently-sorted column (here, validity_end_date via defaultSorted) gets a trailing
// sort-arrow decoration as a sibling text node -- strip it, it's incidental to what this test
// actually checks (i18n of the header labels). Mirrors the same helper in
// Practice/PracticeTables.test.jsx.
function getRenderedHeaders(container) {
    return [...container.querySelectorAll("thead tr:first-child th")].map(
        (th) => th.textContent.replace(/ [▲▼]$/, "")
    );
}

beforeEach(() => {
    global.fetch = vi.fn().mockResolvedValue({
        ok: true,
        status: 200,
        json: () =>
            Promise.resolve({
                adhesions: [
                    {
                        id: 1,
                        user: {
                            id: 7,
                            adherent_number: "A007",
                            last_name: "Blin",
                            first_name: "Ana",
                        },
                        validity_start_date: null,
                        validity_end_date: null,
                        last_reminder: null,
                        adhesion_price: { price: 42 },
                    },
                ],
                pages: 1,
                total: 1,
            }),
    });
});

afterEach(async () => {
    await i18n.changeLanguage("fr");
    vi.clearAllMocks();
});

describe("AdhesionList", () => {
    test("renders the translated column headers and one real row, plus the totalCount footer", async () => {
        await i18n.changeLanguage("fr");
        const { container } = render(<AdhesionList />);

        const got = getRenderedHeaders(container);
        for (const header of [
            "Nom",
            "Prénom",
            "Date de début",
            "Date de fin",
            "Prix de l'adhésion",
            "Actions",
            "Dernière relance",
        ]) {
            expect(got).toContain(header);
        }

        expect(await screen.findByText("Blin")).toBeInTheDocument();
        expect(screen.getByText("Ana")).toBeInTheDocument();
        expect(screen.getByText("A007")).toBeInTheDocument();

        // totalCount -> the h3 footer, fed from `this.state.total` set by the fetch response
        // above (data.adhesions || [] fallback, and the new totalCount prop on TanStackGrid).
        expect(
            await screen.findByText("1 adhésion au total")
        ).toBeInTheDocument();
    });

    // Bug fix: the endDate column's "soon expiring" filter used to render its label
    // permanently red regardless of toggle state (only the icon's DOM class actually
    // flipped) -- see docs/KnownIssues.md's 2026-12-07 manual QA pass. The icon and label
    // must now move together, driven by the table's own filter value.
    test("the endDate column's 'soon expiring' filter toggles icon and label together, and reports its state via onChange", async () => {
        await i18n.changeLanguage("fr");
        const { container } = render(<AdhesionList />);

        await screen.findByText("Blin");

        // Re-queried after every interaction rather than cached: AdhesionList's own
        // `columns` array (and thus the Filter component's identity) is rebuilt on every
        // render, including the loading-state renders fetchData triggers, which remounts
        // this DOM node -- a stale reference would silently stop reflecting live state.
        const getFilterIcon = () =>
            container.querySelector(".fa-exclamation-circle");
        const getFilterLabel = () => screen.getByText("Bientôt expirés");

        expect(getFilterIcon()).toHaveClass("text-muted");
        expect(getFilterIcon()).not.toHaveClass("text-danger");
        expect(getFilterLabel()).toHaveClass("text-muted");
        expect(getFilterLabel()).not.toHaveClass("text-danger");

        await userEvent.click(getFilterIcon());

        await waitFor(() => {
            const lastCall = global.fetch.mock.calls.at(-1);
            const body = JSON.parse(lastCall[1].body);
            expect(body.filtered).toEqual([
                { id: "validity_end_date", value: true },
            ]);
        });

        expect(getFilterIcon()).toHaveClass("text-danger");
        expect(getFilterIcon()).not.toHaveClass("text-muted");
        expect(getFilterLabel()).toHaveClass("text-danger");
        expect(getFilterLabel()).not.toHaveClass("text-muted");

        await userEvent.click(getFilterIcon());

        await waitFor(() => {
            const lastCall = global.fetch.mock.calls.at(-1);
            const body = JSON.parse(lastCall[1].body);
            expect(body.filtered).toEqual([
                { id: "validity_end_date", value: false },
            ]);
        });

        expect(getFilterIcon()).toHaveClass("text-muted");
        expect(getFilterIcon()).not.toHaveClass("text-danger");
        expect(getFilterLabel()).toHaveClass("text-muted");
        expect(getFilterLabel()).not.toHaveClass("text-danger");
    });
});
