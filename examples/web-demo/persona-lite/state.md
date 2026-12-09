# App
URL: http://127.0.0.1:8765/
Viewport: 390x844
Languages: en
Brief: ../config/brief.md

# States
## fresh
Persona: You are opening the app for the first time; nothing of yours is in it yet.
Reset:
```js
localStorage.clear()
```

## fresh_copied
Persona: You are opening the app for the first time; nothing of yours is in it yet. A friend has just sent you the full name of a plant, Monstera deliciosa 'Thai Constellation', and you have copied it: it is on your clipboard.
Reset:
```js
localStorage.clear()
```
Clipboard: Monstera deliciosa 'Thai Constellation'

## settled
Persona: You have been using this app for a few weeks. Your plants are already in it: a fern, a basil, a cactus, a spider plant and a peace lily.
Reset:
```js
localStorage.clear()
```
Seed: ../config/seed-settled.js

# Read
../config/state.js
