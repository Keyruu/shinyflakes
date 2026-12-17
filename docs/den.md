# How Den works in Shinyflakes

Open **How it works → [Den](https://shinyflakes.keyruu.de/#/view/den/)** on
the fleet map. In any of the three walkthroughs, choose **Open details →
Properties** on a card to see the Nix snippet behind it. The arrows describe
**Nix evaluation**, not traffic between running machines.

## Aspects and classes

Why does a desktop tool need settings in two places? The machine enables KDE
Connect, while the user decides whether to run its service and tray indicator.
An **aspect** keeps those related choices together.

[![The tools bundle includes KDE Connect. Its nixos module configures the machine and its homeManager module configures the user service.](https://shinyflakes.keyruu.de/den-aspects.png)](https://shinyflakes.keyruu.de/#/view/denAspects/)

[Aspects & classes on the interactive map](https://shinyflakes.keyruu.de/#/view/denAspects/) · [Den: aspects](https://den.denful.dev/explanation/aspects/) · [Class modules](https://den.denful.dev/explanation/class-modules/)

The [flake](../flake.nix) discovers the [KDE Connect aspect](../modules/aspects/tools/kdeconnect.nix).
Discovery defines it. The [tools bundle](../modules/aspects/tools/default.nix)
selects it through `includes`.

- **Scope** answers “whose aspect tree are we following?” Here the tools
  bundle comes from a user.
- **Class** answers “which module system merges this setting?” The same
  aspect contributes `programs.kdeconnect.enable` to `nixos` and
  `services.kdeconnect` to `homeManager`.

[Shinyflakes defaults](../modules/den.nix) give users the Home Manager class
and include `den.batteries.user-aspects` on hosts. That second choice lets the
user's NixOS settings reach the host. The reverse direction is separate:
a user can include `den.batteries.host-aspects` to receive Home Manager
settings from the host's aspect tree.

## Quirks and pipes

How does an app on `glass` get an OIDC client on `shard` without a second
client declaration? A **quirk** is data emitted under a registered name.
A **pipe** tells Den how to route that data.

[![During Nix evaluation, the service registry emits OIDC records on glass. A policy collects them for Pocket ID on shard.](https://shinyflakes.keyruu.de/den-pipes.png)](https://shinyflakes.keyruu.de/#/view/denPipes/)

[Quirks & pipes on the interactive map](https://shinyflakes.keyruu.de/#/view/denPipes/) · [Den: quirks and pipes](https://den.denful.dev/explanation/quirks-and-pipes/)

1. **Produce.** The [registry](../modules/aspects/options/my/services.nix)
   reads the host's merged `services.my` settings. Each service with
   `oidc.enable = true` contributes a record to `oidc-config`. By default
   those records stay in the producer's scope.
2. **Collect.** The [host policy](../modules/policies/services-collect.nix)
   registers the quirk name and applies this rule to every host:

   ```nix
   pipe.from "oidc-config" [ (pipe.collect ({ host, ... }: true)) ]
   ```

   `pipe.from` selects the named data. The predicate accepts every sibling
   host. A host with no OIDC services contributes no client records.
3. **Consume.** The [Pocket ID module](../modules/aspects/server/pocket-id/provisioning.nix)
   takes `oidc-config` as an argument. On `shard`, it turns the records into
   `services.pocket-id.runtime.client` entries keyed by service name.

A missing client and a denied login are different problems. Check the
producer and pipe for the first, then the client's allowed group and user
membership for the second. See [Add a Pocket ID OIDC client](pocket-id-oidc.md).

## Entities and schemas

An **entity** describes something that exists. Its **schema** defines the
fields that records of that kind share. Den has hosts, users on hosts, and
standalone homes. Shinyflakes adds a custom kind for people.

[![The public schema and private declarations form a typed people registry. Pocket ID reads service-access and Headscale reads canAccess.](https://shinyflakes.keyruu.de/den-entities.png)](https://shinyflakes.keyruu.de/#/view/denEntities/)

[Entities & schemas on the interactive map](https://shinyflakes.keyruu.de/#/view/denEntities/) · [Den: entities](https://den.denful.dev/explanation/entities/)

The [public definition](../modules/entities/people.nix) marks
`den.schema.people.isEntity = true` and defines `den.people` as a set of
records. Each record imports the schema. The values live in the private
submodule; the diagram uses field names only.

Two modules read the same registry directly, without a collection pipe.
[Pocket ID](../modules/aspects/server/pocket-id/provisioning.nix) uses
`service-access` to derive group membership. [Headscale](../modules/aspects/server/headscale.nix)
uses `canAccess` to grant access to named networks. Only the server link still
uses a static WireGuard peer. Declaring a person does **not**
create a login on a machine or a Home Manager configuration.
