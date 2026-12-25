import arena from './arena.js';
import connect4 from './connect4.js';
import domino from './domino.js';
import hop from './hopscotch.js';
import ludo from './ludo.js';
import pool from './pool.js';
import quiz from './quiz.js';
import race from './race.js';
import snakes from './snakes.js';
import talent from './talent.js';
import word from './word.js';

export const GAMES = { arena, quiz, ludo, snakes, domino, word, connect4, race, talent, pool, hop };
export const GAME_KEYS = Object.keys(GAMES);
/** Games in which two whole rooms can play against each other. */
export const TEAM_GAMES = GAME_KEYS.filter((k) => GAMES[k].teams);
