// commit-and-tag-version (`npm run bump`): every port shares the npm version.
// The files and their patterns are listed in scripts/versions.mjs.
import { bumpFiles } from './scripts/versions.mjs';

export default {
  bumpFiles: [
    { filename: 'package.json', type: 'json' },
    { filename: 'package-lock.json', type: 'json' },
    ...bumpFiles(),
  ],
};
