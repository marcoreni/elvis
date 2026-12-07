// Regression coverage for infosFromUser's consent_docs derivation. Covers two past bugs (see
// git history for both):
// - a has_consented: null row used to crash here with `TypeError: Cannot read properties of
//   null (reading 'toString')`, taking down the whole UserEdit/Wizard island on page load.
// - `expected_answer` was read off the `consent_document_user` row (`doc`), which never has
//   that column -- it lives on the `consent_document` itself -- so a checkbox-type doc's
//   explicit `false` answer always fell through to `.toString()`, pre-filling the *string*
//   "false", which `AlertCheckbox` (`Boolean(value)`) renders as checked.

import { infosFromUser } from "./obj";

function makeUser(consentDocumentUsers) {
    return {
        addresses: [],
        telephones: [],
        consent_document_users: consentDocumentUsers,
    };
}

describe("infosFromUser consent_docs derivation", () => {
    test("a has_consented: null row (an existing unanswered doc) does not throw, and is left unanswered", () => {
        const user = makeUser([
            { consent_document_id: 1, has_consented: null },
        ]);

        let infos;
        expect(() => {
            infos = infosFromUser(user);
        }).not.toThrow();

        expect(infos.consent_docs.id_1.agreement).toBeUndefined();
    });

    test('yes/no-radio-type doc (no matching consentDocs entry) with has_consented: false derives the string "false"', () => {
        const user = makeUser([
            { consent_document_id: 1, has_consented: false },
        ]);

        const infos = infosFromUser(user);

        expect(infos.consent_docs.id_1.agreement).toBe("false");
    });

    test('yes/no-radio-type doc (expected_answer: false) with has_consented: true derives the string "true"', () => {
        const user = makeUser([
            { consent_document_id: 1, has_consented: true },
        ]);
        const consentDocs = [{ id: 1, expected_answer: false }];

        const infos = infosFromUser(user, consentDocs);

        expect(infos.consent_docs.id_1.agreement).toBe("true");
    });

    test("no consent_document_users produces an empty consent_docs object", () => {
        const user = makeUser([]);

        const infos = infosFromUser(user);

        expect(infos.consent_docs).toEqual({});
    });

    test('checkbox-type doc (expected_answer: true) with has_consented: false derives a falsy value, not the truthy string "false"', () => {
        // `expected_answer` lives on the `consent_document` (passed here as `consentDocs`),
        // not on the `consent_document_user` row -- reading it off the wrong record always
        // fell through to `.toString()`, pre-filling the checkbox's field with the string
        // "false", which is truthy (`Boolean("false") === true`) and so rendered an explicit
        // refusal as checked.
        const user = makeUser([
            { consent_document_id: 1, has_consented: false },
        ]);
        const consentDocs = [{ id: 1, expected_answer: true }];

        const infos = infosFromUser(user, consentDocs);

        expect(infos.consent_docs.id_1.agreement).toBe(false);
        expect(Boolean(infos.consent_docs.id_1.agreement)).toBe(false);
    });

    test("checkbox-type doc (expected_answer: true) with has_consented: true derives a truthy boolean", () => {
        const user = makeUser([
            { consent_document_id: 1, has_consented: true },
        ]);
        const consentDocs = [{ id: 1, expected_answer: true }];

        const infos = infosFromUser(user, consentDocs);

        expect(infos.consent_docs.id_1.agreement).toBe(true);
    });
});
