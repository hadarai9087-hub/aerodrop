import crypto from 'node:crypto';

const passcode = process.argv[2];
if (!passcode) {
  console.error('Usage: node scripts/hash-passcode.js "<passcode>"');
  process.exit(1);
}

const salt = crypto.randomBytes(16).toString('hex');
const derived = crypto.scryptSync(passcode, salt, 64).toString('hex');
console.log(`scrypt:${salt}:${derived}`);
