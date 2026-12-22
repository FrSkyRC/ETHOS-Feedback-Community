# Pictures of the Jet wizard

Top views of the 4 layouts, the surfaces coloured (orange: ailerons, elevons, flaperons;
blue: tailerons; purple: rudders; cyan: canard; yellow: flaps; teal: leading edge flaps;
red: thrust vectoring):

| Files | Layout | Source |
|---|---|---|
| j10*.png | Canard delta (like J-10) | J-10 three-view drawing by Kaboldy, Wikimedia Commons, [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/). The coloured versions are under the same licence |
| f22*.png | Tailerons, 2 rudders (like F-22) | F-22 three-view drawing, U.S. Air Force, public domain |
| f18*.png | Tailerons, LEX (like F-18) | F/A-18 HARV three-view drawing, NASA, public domain |
| f35*.png | Tailerons, flaperons (like F-35) | F-35A three-view drawing, jsf.mil, public domain |

- `<layout>.png`: the tile of the Layout page
- `<layout>_base.png`: the top view, all surfaces grey
- `<layout>_<surface>.png`: a surface in its colour, drawn over the top view when the model has it

`make_pictures.py` builds them from the coloured top views; it prints the sizes and
positions of the `PICTURES` table of `main.lua`.
