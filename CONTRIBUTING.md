# Contribuir

Se aceptan contribuciones: arreglos, pruebas, documentos y funciones que sigan las reglas de [AGENTS](AGENTS.md) y de [desarrollo](docs/development.md). Lo que debe compartirse con otras apps de la suite va a [nu9ve/core](https://github.com/nu9ve/core), no aquí: `vendor/nu9ve-core/` es una copia fijada y no se edita.

## Licencia de lo que aportas

Lo que aportas entra bajo la misma licencia que el resto del repo: **MIT o Apache-2.0, a elección de quien lo use** ([LICENSE-MIT](LICENSE-MIT), [LICENSE-APACHE](LICENSE-APACHE)). No hay CLA.

## Developer Certificate of Origin (DCO)

Cada commit lleva una línea `Signed-off-by` con tu nombre y tu correo. Con ella certificas el [Developer Certificate of Origin 1.1](https://developercertificate.org/): que tienes derecho a aportar ese cambio bajo la licencia del repo. Git la agrega solo:

```bash
git commit -s
```

Un commit sin esa línea no se integra. Para firmar commits que ya hiciste: `git rebase --signoff master`.

## Cómo

1. Abre un issue antes de un cambio grande, para acordar el enfoque.
2. Corre las pruebas de lo que tocas antes de mandar el cambio ([validación](docs/development.md#validación-proporcionada-al-cambio)). Las pruebas usan carpetas temporales y discos simulados: nunca tus tarjetas ni tus discos reales. El CI corre sólo a mano.
3. Un pull request por cambio, con un mensaje que diga qué cambia y si rompe algo.

Los documentos están en español.
