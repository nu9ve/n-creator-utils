# nu9ve-lights

El dominio de las luces de la suite ([`nu9ve-lights-v1`](../../contracts/nu9ve-lights-v1.md)), sin ningún
protocolo. Lo usa el agente `nu9ve`; cada protocolo (`nu9ve-hue`, `nu9ve-kasa`) implementa su `trait`.

- `id::kind` dice si un texto es un id de aparato, habitación, zona, grupo de la suite, escena o puente (§1).
- `State`: `problem`, `parse`, `diff` (lo que se manda para pasar de lo leído a lo deseado), `merge`,
  `shown_in` (si la persona no lo cambió) y `state::preview` (un `#rrggbb` aproximado) (§3).
- `library`: `parse` de los archivos de cada capa, `resolve` de la vista de una app en un perfil y las
  transiciones fijas (§4 y §5).
- `hold::Holds`: retenciones apiladas por aparato que devuelven lo que había, salvo lo cambiado a mano (§6).
- `queue::Queue`: la cola de un puente; el último valor gana y sale uno por intervalo (§7).
- `Protocol`: lo que el agente le pide a un protocolo (`snapshot`, `apply`, `recall`, `updates`, `interval`).
- `fake`: un protocolo en memoria con latencia, fallos y cambios a mano; en QA lee y escribe archivos
  (`NU9VE_QA_LIGHTS`, §11).

Las pruebas leen [`data/lights-examples-v1.json`](../../data/lights-examples-v1.json), el mismo archivo que
comprueba `python3 -I scripts/lights-examples.py --check`.
