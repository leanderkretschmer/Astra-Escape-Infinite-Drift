# KI-Texturen: Prompts und Aufbereitung

Rohbilder (1024×1024) mit `python3 Tools/generate_image.py "<Prompt>" <roh>/<datei>.jpg`,
danach `python3 Tools/process_textures.py <roh>` (schreibt nach `App/Rendering/Textures`
und `App/Hub/Textures`, inkl. abgeleiteter Normal-Maps).

| Rohdatei | Prompt (Kern) | Ergebnis |
|---|---|---|
| sky_a.jpg | Seamless deep space panorama … purple and teal nebula, dense star field, deep violet/petrol, magenta & orange accents, no planets | `space_sky.jpg` (linke Hälfte) |
| sky_b.jpg | Deep space background, wispy nebula dark teal/deep violet, faint magenta, dense small stars, mostly dark | `space_sky.jpg` (rechte Hälfte) |
| planet.jpg | Equirectangular alien planet map, teal oceans, green/golden continents, magenta/violet deserts, white clouds | `space_planet.jpg` |
| asteroid.jpg | Seamless tileable grey asteroid rock, craters, pits, cracks, flat lighting | `asteroid_albedo/_normal.jpg` |
| hull.jpg | Seamless spaceship hull, light grey/white panels, rivets, small orange markings | `hull_albedo/_normal.jpg` |
| coin.jpg | Golden sci-fi coin face, embossed rocket + star emblem, notched rim, black background | `coin_face.jpg` |
| fabric.jpg | Seamless white spacesuit fabric, woven canvas, quilted stitching | `suit_fabric_normal.jpg` |
| floor.jpg | Seamless sci-fi floor plates, dark blue-grey, perforated grating, orange seam lines | `station_floor(_normal).jpg` |
| wall.jpg | Seamless station wall panels, white/light grey, recessed seams, orange accents | `station_wall(_normal).jpg` |
| darkmetal.jpg | Seamless dark gunmetal brushed metal, fine panel lines | `station_darkmetal(_normal).jpg` |
| crate.jpg | Side of yellow sci-fi cargo crate, dark reinforced edges, stencil label | `station_crate(_normal).jpg` |
| hatch.jpg | Square maintenance floor hatch, beige/grey, pipes, handles, hazard markings | `station_hatch(_normal).jpg` |

Hinweis Himmel: SceneKit zeigt die Blickrichtung −Z bei u = 0.75 des Panoramas; das Skript
rollt den farbigsten Nebelkern dorthin und zeichnet scharfe Sterne in 4096×2048 darüber.
