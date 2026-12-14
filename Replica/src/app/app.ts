import { Component, HostListener, signal } from '@angular/core';

type ProductColor = 'White' | 'Space Grey' | 'Yellow';
type StoryState = 'Default' | 'Added to cart' | 'Out of stock';

@Component({
  selector: 'app-root',
  imports: [],
  templateUrl: './app.html'
})
export class App {
  protected readonly isMenuOpen = signal(false);
  protected readonly isSearchOpen = signal(false);
  protected readonly searchQuery = signal('');
  protected readonly selectedColor = signal<ProductColor>('Space Grey');
  protected readonly selectedStory = signal<StoryState>('Default');
  protected readonly isAdded = signal(false);
  private readonly searchableItems = ['Getting started', 'Build components in isolation', 'Write stories', 'Test your UI', 'Document components', 'Integrations'];

  protected searchResults(): string[] {
    const query = this.searchQuery().trim().toLowerCase();
    return query
      ? this.searchableItems.filter((item) => item.toLowerCase().includes(query))
      : this.searchableItems.slice(0, 4);
  }

  protected toggleMenu(): void {
    this.isMenuOpen.update((open) => !open);
  }

  protected closeMenu(): void {
    this.isMenuOpen.set(false);
  }

  protected toggleSearch(): void {
    this.isSearchOpen.update((open) => !open);
    this.searchQuery.set('');
  }

  protected closeSearch(): void {
    this.isSearchOpen.set(false);
  }

  protected onSearchInput(event: Event): void {
    const target = event.target;
    if (target instanceof HTMLInputElement) {
      this.searchQuery.set(target.value);
    }
  }

  protected selectColor(color: ProductColor): void {
    this.selectedColor.set(color);
  }

  protected selectStory(story: StoryState): void {
    this.selectedStory.set(story);
    this.isAdded.set(story === 'Added to cart');
  }

  protected addToCart(): void {
    this.isAdded.update((added) => !added);
    this.selectedStory.set(this.isAdded() ? 'Added to cart' : 'Default');
  }

  @HostListener('document:keydown', ['$event'])
  protected handleKeyboardShortcut(event: KeyboardEvent): void {
    if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'k') {
      event.preventDefault();
      this.toggleSearch();
    } else if (event.key === 'Escape') {
      this.closeSearch();
      this.closeMenu();
    }
  }
}
