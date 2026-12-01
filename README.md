# Advent 2026

A shared advent tracker for a group: join activities (e.g. a chapter of Luke a day, a daily run) and tick off each day from 1 to 24 December. Works on phones, no accounts needed.

## Files

- `index.html`: the whole site (served by GitHub Pages).
- `setup.sql`: sets up the Supabase database. Paste it into the Supabase SQL Editor and run it; it's safe to run again.
- `header.jpg`: header photo (blurred and grained).
- `icon.svg`, `favicon-32.png`, `apple-touch-icon.png`, `icon-192.png`, `icon-512.png`, `manifest.webmanifest`: tab and home-screen icons.

## Notes

- Set the organiser PIN in `setup.sql` on the line marked `CHANGE ME` before running it. Tap **Organiser** at the bottom of the site to add or edit challenges.
- Everyone joins with their name and a 4-digit code, and uses the same name and code to sign in on other devices.
- Challenges belong to a year, so each December people join afresh.

Header: Photo by <a href="https://unsplash.com/@shaikhulud?utm_source=unsplash&amp;utm_medium=referral&amp;utm_content=creditCopyText">Maxim Tolchinskiy</a> on <a href="https://unsplash.com/photos/close-up-of-a-decorated-christmas-tree-with-lights-jWFEK7B3x8Y?utm_source=unsplash&amp;utm_medium=referral&amp;utm_content=creditCopyText">Unsplash</a>
