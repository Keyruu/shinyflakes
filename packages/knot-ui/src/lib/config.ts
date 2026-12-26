export const KNOT_HOST = "knot.keyruu.de";
export const KNOT_ORIGIN = `https://${KNOT_HOST}`;
/** The knot's own service DID: the audience of knot-wide calls like listSpaces. */
export const KNOT_DID = `did:web:${KNOT_HOST}`;

/** Whose Tangled profile supplies the pinned repos on the front page. */
export const PROFILE_DID = "did:plc:tslldt2xzl33vemmc7ikjtz7";
export const PROFILE_PDS = "https://pds.keyruu.de";
export const PROFILE_URL = "https://tangled.org/keyruu.de";

export const CLONE_URLS = (did: string): [label: string, url: string][] => [
  ["HTTPS", `${KNOT_ORIGIN}/${did}`],
  ["SSH (LAN)", `ssh://git@knot.lab.keyruu.de:2222/${did}`],
];
