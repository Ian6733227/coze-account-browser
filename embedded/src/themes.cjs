'use strict';

const themes = Object.freeze({
  classic: {
    label: '经典浅色', scheme: 'light',
    colors: {surface:'#ffffff', sidebar:'#f7f7f5', hover:'#efefec', selected:'#e9e9e6', border:'#d9d9d4', primary:'#292622', text:'#171717', muted:'#62625e', error:'#a53842', 'on-primary':'#ffffff'}
  },
  paper: {
    label: '暖纸', scheme: 'light',
    colors: {surface:'#fffcf7', sidebar:'#f4ede1', hover:'#eee4d4', selected:'#e7d8c1', border:'#d7c7b0', primary:'#76542d', text:'#332a20', muted:'#685844', error:'#a02f39', 'on-primary':'#ffffff'}
  },
  forest: {
    label: '松林', scheme: 'light',
    colors: {surface:'#fbfdfb', sidebar:'#edf4ef', hover:'#dfebe3', selected:'#cfe1d6', border:'#bfd3c6', primary:'#24583d', text:'#182e23', muted:'#4d6658', error:'#a13243', 'on-primary':'#ffffff'}
  },
  ocean: {
    label: '海湾', scheme: 'light',
    colors: {surface:'#fbfdff', sidebar:'#edf3fa', hover:'#dfeaf5', selected:'#d0e1f3', border:'#bfd0e3', primary:'#245790', text:'#162c46', muted:'#4c6480', error:'#a73043', 'on-primary':'#ffffff'}
  },
  iris: {
    label: '鸢尾', scheme: 'light',
    colors: {surface:'#fdfbff', sidebar:'#f2edf8', hover:'#e8dff2', selected:'#ded0ed', border:'#ccbddb', primary:'#684489', text:'#30243f', muted:'#655175', error:'#a33250', 'on-primary':'#ffffff'}
  },
  graphite: {
    label: '石墨深色', scheme: 'dark',
    colors: {surface:'#1c1e24', sidebar:'#16181d', hover:'#292d36', selected:'#343b48', border:'#464c59', primary:'#b3c9ff', text:'#eff2f7', muted:'#b0b8c8', error:'#ff9aaa', 'on-primary':'#152541'}
  }
});

function knownTheme(id) { return typeof id === 'string' && Object.hasOwn(themes, id); }

module.exports = { themes, knownTheme };
