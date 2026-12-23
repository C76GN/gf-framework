# GF Starter

Import the original ZIP into an empty directory using the Godot Project Manager, or extract it and import project.godot. Wait for the first editor import to finish.

- Press F5 to run the empty Main scene. It waits for Gf.init() and intentionally shows no UI.
- Open examples/counter.tscn and press F6 to try the optional counter. Click to advance from 0 to 1.
- Put application startup and registration in main.gd. When a feature needs independent reuse or lifetime, create its folder under modules/ in the Godot folder picker. Select that folder to add entry.gd in the GF workspace. Select the module again to add a Model, System or Command. Each role folder is created on demand.
- Expose project operations through entry.gd and keep implementation scripts local. Put independent resources in shared/.

The template-only GF Starter editor plugin chooses a unique user directory on first import. Keep project.godot in version control. Changing the display name preserves saves. Start each new product from the original ZIP. Copying an already initialized project also copies its save directory identifier. To separate such a copy, set a new application/config/custom_user_dir_name before running it.

This project includes the GF kernel, editor plugin, module tool and license. Install optional packages separately.
