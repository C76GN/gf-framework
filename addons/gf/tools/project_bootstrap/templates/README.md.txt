# GF Starter

Open project.godot in the Godot editor, wait for import and run the project.
The empty template starts GF on a plain Main node. The counter template also provides a button to change 0 to 1.

- app/main.gd starts GF. Choose registration order, lifetime and release in the application.
- Use the GF workspace to create a module under modules/ when it needs a separate lifetime or reuse.
- Add a model, system or command inside the selected module. Small changes can stay in existing scripts.
- Treat entry.gd as the public surface. Pass collaborators in from the application. Keep internal scripts local.
- Keep reusable, independent resources in shared/. Do not make shared depend on features.

Each newly generated project has a persistent custom user directory in project.godot.
Changing the display name keeps your saves. A copy of this project shares the same saves
until you choose a different application/config/custom_user_dir_name for the copy.

This project includes the verified GF kernel and creation tool. Manage other packages separately.
The creator will never update these files. Delete or change the sample in your project as needed.
